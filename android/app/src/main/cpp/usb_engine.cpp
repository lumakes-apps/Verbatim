// Verbatim USB 音訊引擎（USB 獨占模式第 2 階段）：常駐的等時串流 + 環形緩衝區。
//
// 執行緒：
// - 寫入端（ExoPlayer 播放執行緒）：write() 把 PCM 轉成 DAC 的整數格式放進環形緩衝區。
// - 事件執行緒（libusb）：OUT callback 依 DAC 回饋決定每個封包的取樣數，從環形緩衝區取資料；
//   暫停或資料不夠時補 0。回饋 callback 更新回饋值。
// 環形緩衝區是單一寫入者、單一讀取者，用兩個單調遞增的位元組計數器（atomic）。

#include <jni.h>
#include <android/log.h>
#include <libusb.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <climits>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#define TAG "UsbEngine"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, TAG, __VA_ARGS__)

namespace {

constexpr int OUT_TRANSFERS = 4;
constexpr int OUT_PACKETS = 32;  // high-speed：32 個 microframe = 4 ms；4 個在途 = 16 ms
constexpr int FB_TRANSFERS = 2;
constexpr int FB_PACKETS = 4;

// 測試用：照常消耗資料（位置、速度都跟真的一樣），但送 0 出去
std::atomic<bool> gTestMute{false};

struct Stream {
    libusb_device_handle* h = nullptr;
    int epOut = 0, epFb = 0, fbPacket = 4;
    int rate = 0, channels = 2, subslot = 3, bits = 24, frameBytes = 6, maxFrames = 0, maxPacket = 0;
    double nominal = 0;

    std::vector<uint8_t> ring;
    size_t cap = 0;
    std::atomic<uint64_t> wpos{0}, rpos{0};

    std::atomic<bool> running{true};
    std::atomic<bool> paused{true};
    std::atomic<bool> priming{true};  // 跳轉／開始後先等緩衝有 primeBytes 才開始送（避免開頭補 0）
    std::atomic<bool> gone{false};    // DAC 被拔掉
    size_t primeBytes = 0;
    std::atomic<int> active{0};
    std::atomic<int> outActive{0};        // 資料端點還在跑的傳輸數
    std::atomic<long long> lastOkMs{0};   // 最後一次資料傳輸成功完成的時間
    std::atomic<int> lastStatus{0};       // 最後一次失敗的傳輸狀態（libusb_transfer_status）
    std::atomic<int> lastSubmitErr{0};    // 最後一次重送失敗的錯誤碼
    std::atomic<bool> deadLogged{false};
    std::atomic<long long> played{0};     // 從環形緩衝區取走、送上 USB 的取樣數
    std::atomic<long long> underruns{0};  // 播放中資料不夠、補了 0 的封包數
    std::atomic<long long> packetErrors{0};

    // 回饋（事件執行緒寫，其他執行緒只讀來顯示）
    std::atomic<double> fb{0};
    int fbShift = 99, fbCand = 99, fbCandN = 0, fbRejectRun = 0;
    std::atomic<long long> fbGood{0}, fbBad{0}, fbShort{0}, fbReject{0};
    std::atomic<uint32_t> fbLastRaw{0};

    double acc = 0;  // 事件執行緒專用
    std::vector<libusb_transfer*> xfers;
    std::vector<std::vector<uint8_t>> bufs;
};

struct Engine {
    libusb_context* ctx = nullptr;
    libusb_device_handle* h = nullptr;
    int ctrlIf = 0, streamIf = 0, clock = 0;
    std::atomic<bool> alive{true};
    std::thread events;
    Stream* s = nullptr;
    std::mutex lock;  // 保護 s 的建立與拆除（write 與 start/stop 不會同時發生，但保險）
};

void fill(Stream* s, libusb_transfer* x) {
    uint8_t* out = x->buffer;
    int off = 0;
    bool paused = s->paused.load();
    double fb = s->fb.load();
    for (int i = 0; i < x->num_iso_packets; i++) {
        s->acc += fb;
        int n = static_cast<int>(s->acc);
        s->acc -= n;
        if (n > s->maxFrames) n = s->maxFrames;
        size_t want = static_cast<size_t>(n) * s->frameBytes;
        size_t take = 0;
        bool consume = !paused;
        if (consume && s->priming) {
            uint64_t avail = s->wpos.load(std::memory_order_acquire) - s->rpos.load(std::memory_order_relaxed);
            if (avail >= s->primeBytes) s->priming = false; else consume = false;
        }
        if (consume) {
            uint64_t r = s->rpos.load(std::memory_order_relaxed);
            uint64_t avail = s->wpos.load(std::memory_order_acquire) - r;
            take = std::min<uint64_t>(want, avail - avail % s->frameBytes);
            size_t at = r % s->cap;
            size_t first = std::min(take, s->cap - at);
            memcpy(out + off, s->ring.data() + at, first);
            if (take > first) memcpy(out + off + first, s->ring.data(), take - first);
            s->rpos.store(r + take, std::memory_order_release);
            s->played += take / s->frameBytes;
            if (take < want) s->underruns++;
            if (gTestMute) memset(out + off, 0, take);
        }
        if (take < want) memset(out + off + take, 0, want - take);
        x->iso_packet_desc[i].length = want;
        off += want;
    }
    x->length = off;
}

long long nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

void LIBUSB_CALL onOut(libusb_transfer* x) {
    auto* s = static_cast<Stream*>(x->user_data);
    if (x->status == LIBUSB_TRANSFER_NO_DEVICE) s->gone = true;
    if (x->status == LIBUSB_TRANSFER_COMPLETED) {
        s->lastOkMs = nowMs();
        for (int i = 0; i < x->num_iso_packets; i++)
            if (x->iso_packet_desc[i].status != LIBUSB_TRANSFER_COMPLETED) s->packetErrors++;
    } else if (x->status != LIBUSB_TRANSFER_CANCELLED) {
        s->lastStatus = x->status;
    }
    if (!s->running || x->status == LIBUSB_TRANSFER_CANCELLED || x->status == LIBUSB_TRANSFER_NO_DEVICE) {
        s->active--; s->outActive--;
        return;
    }
    fill(s, x);
    int r = libusb_submit_transfer(x);
    if (r != 0) { if (r == LIBUSB_ERROR_NO_DEVICE) s->gone = true; s->lastSubmitErr = r; s->active--; s->outActive--; }
}

void LIBUSB_CALL onFeedback(libusb_transfer* x) {
    auto* s = static_cast<Stream*>(x->user_data);
    if (x->status == LIBUSB_TRANSFER_COMPLETED) {
        for (int i = 0; i < x->num_iso_packets; i++) {
            auto& d = x->iso_packet_desc[i];
            if (d.status != LIBUSB_TRANSFER_COMPLETED) { s->fbBad++; continue; }
            if (d.actual_length < 3) { s->fbShort++; continue; }
            const uint8_t* b = libusb_get_iso_packet_buffer_simple(x, i);
            uint32_t v = b[0] | (b[1] << 8) | (b[2] << 16) | (d.actual_length >= 4 ? (uint32_t)b[3] << 24 : 0);
            s->fbLastRaw = v;
            double raw = v / 65536.0;
            if (s->fbShift == 99) {
                // 偵測格式（Q16.16 或其他位移）：連續 16 個一致才鎖定，避免切時脈時的暫態值鎖錯
                int cand = 99;
                for (int sh = -4; sh <= 4; sh++) {
                    if (std::fabs(std::ldexp(raw, sh) / s->nominal - 1) < 0.02) { cand = sh; break; }
                }
                if (cand != 99 && cand == s->fbCand) s->fbCandN++; else { s->fbCand = cand; s->fbCandN = cand == 99 ? 0 : 1; }
                if (s->fbCandN >= 16) s->fbShift = cand;
                s->fbReject++;
                continue;
            }
            double f = std::ldexp(raw, s->fbShift);
            if (std::fabs(f / s->nominal - 1) > 0.05) {
                s->fbReject++;
                if (++s->fbRejectRun >= 256) { s->fbShift = 99; s->fbCandN = 0; s->fbRejectRun = 0; } // 一直不合：重新偵測
                continue;
            }
            s->fbRejectRun = 0;
            s->fb = f;
            s->fbGood++;
        }
    } else if (x->status != LIBUSB_TRANSFER_CANCELLED) {
        s->fbBad++;
    }
    if (!s->running || x->status == LIBUSB_TRANSFER_CANCELLED || x->status == LIBUSB_TRANSFER_NO_DEVICE) {
        s->active--;
        return;
    }
    if (libusb_submit_transfer(x) != 0) s->active--;
}

void stopStream(Engine* e) {
    Stream* s = e->s;
    if (!s) return;
    s->running = false;
    for (auto* x : s->xfers) libusb_cancel_transfer(x);
    for (int i = 0; i < 100 && s->active > 0; i++) std::this_thread::sleep_for(std::chrono::milliseconds(10));
    if (s->active > 0) LOGW("stopStream：仍有 %d 個傳輸未結束", s->active.load());
    for (auto* x : s->xfers) libusb_free_transfer(x);
    libusb_set_interface_alt_setting(e->h, e->streamIf, 0);
    LOGI("串流停止：送出 %lld 取樣、補 0 封包 %lld、錯誤封包 %lld、回饋 好 %lld／壞 %lld／短 %lld／拒 %lld",
         s->played.load(), s->underruns.load(), s->packetErrors.load(),
         s->fbGood.load(), s->fbBad.load(), s->fbShort.load(), s->fbReject.load());
    e->s = nullptr;
    delete s;
}

int currentRate(libusb_device_handle* h, int clock, int ctrlIf) {
    uint8_t b[4];
    if (libusb_control_transfer(h, 0xA1, 0x01, 0x0100, (clock << 8) | ctrlIf, b, 4, 1000) < 4) return -1;
    return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
}

Engine* fromHandle(jlong h) { return reinterpret_cast<Engine*>(h); }

/** UAC2 音量（feature unit [unit]、聲道 [ch]）：GET CUR，單位 1/256 dB；讀不到回傳 INT32_MIN。 */
int volumeCur(libusb_device_handle* h, int ctrlIf, int unit, int ch) {
    uint8_t b[2];
    if (libusb_control_transfer(h, 0xA1, 0x01, (0x02 << 8) | ch, (unit << 8) | ctrlIf, b, 2, 1000) < 2) return INT32_MIN;
    return static_cast<int16_t>(b[0] | (b[1] << 8));
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_open(JNIEnv*, jobject, jint fd, jint ctrlIf, jint streamIf, jint clock) {
    auto* e = new Engine();
    e->ctrlIf = ctrlIf; e->streamIf = streamIf; e->clock = clock;
    libusb_set_option(nullptr, LIBUSB_OPTION_NO_DEVICE_DISCOVERY);
    int r = libusb_init(&e->ctx);
    if (r == 0) r = libusb_wrap_sys_device(e->ctx, (intptr_t)fd, &e->h);
    // Kotlin 端已用 claimInterface(force = true) 接管；同一個 fd 再 claim 會直接成功
    if (r == 0) r = libusb_claim_interface(e->h, ctrlIf);
    if (r == 0) r = libusb_claim_interface(e->h, streamIf);
    if (r != 0) {
        LOGW("open 失敗：%s", libusb_error_name(r));
        if (e->h) libusb_close(e->h);
        if (e->ctx) libusb_exit(e->ctx);
        delete e;
        return 0;
    }
    e->events = std::thread([e] {
        timeval tv{0, 50000};
        auto last = std::chrono::steady_clock::now();
        while (e->alive) {
            libusb_handle_events_timeout_completed(e->ctx, &tv, nullptr);
            auto now = std::chrono::steady_clock::now();
            if (now - last > std::chrono::seconds(10)) {
                last = now;
                Stream* s = e->s;
                if (s && !s->paused)
                    LOGI("%d Hz：回饋 %.2f Hz（好 %lld 壞 %lld 短 %lld 拒 %lld，最後原始值 0x%08x），補 0 封包 %lld，錯誤封包 %lld",
                         s->rate, s->fb.load() * 8000, s->fbGood.load(), s->fbBad.load(), s->fbShort.load(),
                         s->fbReject.load(), s->fbLastRaw.load(), s->underruns.load(), s->packetErrors.load());
            }
        }
    });
    LOGI("已接管 DAC（控制 #%d、串流 #%d、時脈 #%d）", ctrlIf, streamIf, clock);
    return reinterpret_cast<jlong>(e);
}

JNIEXPORT jboolean JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_start(JNIEnv*, jobject, jlong handle, jint alt, jint epOut, jint maxPacket,
                                                            jint epFb, jint fbPacket, jint rate, jint channels, jint subslot, jint bits) {
    Engine* e = fromHandle(handle);
    std::lock_guard<std::mutex> g(e->lock);
    stopStream(e);
    libusb_set_interface_alt_setting(e->h, e->streamIf, 0);
    uint8_t req[4] = {(uint8_t)rate, (uint8_t)(rate >> 8), (uint8_t)(rate >> 16), (uint8_t)(rate >> 24)};
    int r = libusb_control_transfer(e->h, 0x21, 0x01, 0x0100, (e->clock << 8) | e->ctrlIf, req, 4, 1000);
    if (r != 4) { LOGW("設定時脈 %d 失敗：%s", rate, libusb_error_name(r)); return false; }
    r = libusb_set_interface_alt_setting(e->h, e->streamIf, alt);
    if (r != 0) { LOGW("切 alt %d 失敗：%s", alt, libusb_error_name(r)); return false; }
    int cur = currentRate(e->h, e->clock, e->ctrlIf);

    auto* s = new Stream();
    s->h = e->h; s->epOut = epOut; s->epFb = epFb; s->fbPacket = fbPacket > 0 ? fbPacket : 4;
    s->rate = rate; s->channels = channels; s->subslot = subslot; s->bits = bits;
    s->frameBytes = subslot * channels;
    s->maxPacket = maxPacket;
    s->maxFrames = maxPacket / s->frameBytes;
    s->nominal = rate / 8000.0;
    s->fb = s->nominal;
    s->cap = static_cast<size_t>(rate / 2) * s->frameBytes;  // 0.5 秒
    s->ring.assign(s->cap, 0);
    s->primeBytes = static_cast<size_t>(rate / 20) * s->frameBytes;  // 50 ms
    s->bufs.reserve(OUT_TRANSFERS + FB_TRANSFERS);

    for (int k = 0; k < FB_TRANSFERS && epFb; k++) {
        s->bufs.emplace_back(s->fbPacket * FB_PACKETS, 0);
        auto* x = libusb_alloc_transfer(FB_PACKETS);
        libusb_fill_iso_transfer(x, e->h, epFb, s->bufs.back().data(), s->bufs.back().size(), FB_PACKETS, onFeedback, s, 1000);
        libusb_set_iso_packet_lengths(x, s->fbPacket);
        s->xfers.push_back(x);
        int sr = libusb_submit_transfer(x);
        if (sr == 0) s->active++; else LOGW("回饋端點送出失敗：%s", libusb_error_name(sr));
    }
    for (int k = 0; k < OUT_TRANSFERS; k++) {
        s->bufs.emplace_back(maxPacket * OUT_PACKETS, 0);
        auto* x = libusb_alloc_transfer(OUT_PACKETS);
        libusb_fill_iso_transfer(x, e->h, epOut, s->bufs.back().data(), 0, OUT_PACKETS, onOut, s, 1000);
        fill(s, x);
        s->xfers.push_back(x);
        int sr = libusb_submit_transfer(x);
        if (sr == 0) { s->active++; s->outActive++; } else LOGW("資料端點送出失敗：%s", libusb_error_name(sr));
    }
    s->lastOkMs = nowMs();
    e->s = s;
    LOGI("開始串流：%d Hz（DAC 回報 %d）、%d-bit（%d bytes）、alt %d", rate, cur, bits, subslot, alt);
    return s->active > 0;
}

/**
 * 寫入 PCM：[isFloat] 為 true 時輸入是 float32，否則 int16；轉成 DAC 的 [bits]-bit 整數（subslot bytes，小端序）。
 * float 來自 16／24-bit 來源時轉回去是精確的（float32 有 24-bit 尾數）。回傳吃掉的輸入位元組數（整數個 frame）。
 */
JNIEXPORT jint JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_write(JNIEnv* env, jobject, jlong handle, jobject buffer, jint offset, jint length, jboolean isFloat) {
    Engine* e = fromHandle(handle);
    Stream* s = e->s;
    if (!s) return 0;
    auto* in = static_cast<uint8_t*>(env->GetDirectBufferAddress(buffer));
    if (!in) return -1;
    in += offset;
    int inSample = isFloat ? 4 : 2;
    int inFrame = inSample * s->channels;
    uint64_t w = s->wpos.load(std::memory_order_relaxed);
    uint64_t space = s->cap - (w - s->rpos.load(std::memory_order_acquire));
    int frames = std::min<uint64_t>(length / inFrame, space / s->frameBytes);
    const double scale = std::ldexp(1.0, s->bits - 1);
    const int64_t maxV = (int64_t(1) << (s->bits - 1)) - 1, minV = -(int64_t(1) << (s->bits - 1));
    const int shift = s->subslot * 8 - s->bits;
    uint8_t tmp[8];
    for (int f = 0; f < frames; f++) {
        for (int c = 0; c < s->channels; c++) {
            const uint8_t* p = in + f * inFrame + c * inSample;
            int64_t v;
            if (isFloat) {
                float x;
                memcpy(&x, p, 4);
                v = static_cast<int64_t>(std::llround(static_cast<double>(x) * scale));
                v = std::clamp(v, minV, maxV);
            } else {
                int16_t x;
                memcpy(&x, p, 2);
                v = static_cast<int64_t>(x) << (s->bits - 16);
            }
            uint32_t u = static_cast<uint32_t>(static_cast<uint64_t>(v) << shift);
            for (int b = 0; b < s->subslot; b++) tmp[b] = static_cast<uint8_t>(u >> (8 * b));
            size_t at = (w + (static_cast<uint64_t>(f) * s->channels + c) * s->subslot) % s->cap;
            for (int b = 0; b < s->subslot; b++) s->ring[(at + b) % s->cap] = tmp[b];
        }
    }
    s->wpos.store(w + static_cast<uint64_t>(frames) * s->frameBytes, std::memory_order_release);
    return frames * inFrame;
}

JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_setTestMute(JNIEnv*, jobject, jboolean mute) { gTestMute = mute; }

JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_setPaused(JNIEnv*, jobject, jlong handle, jboolean paused) {
    Stream* s = fromHandle(handle)->s;
    if (s) s->paused = paused;
}

/** 已送上 USB 的取樣數（從上次 start／flush 起算）。 */
JNIEXPORT jlong JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_playedFrames(JNIEnv*, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    return s ? s->played.load() : 0;
}

/** 環形緩衝區裡還沒送出的取樣數。 */
JNIEXPORT jlong JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_queuedFrames(JNIEnv*, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    return s ? static_cast<jlong>((s->wpos.load() - s->rpos.load()) / s->frameBytes) : 0;
}

/** 清空環形緩衝區（跳轉、換歌時）。呼叫前應已暫停。 */
JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_flush(JNIEnv*, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    if (!s) return;
    bool was = s->paused.exchange(true);
    std::this_thread::sleep_for(std::chrono::milliseconds(2));  // 讓正在填的封包結束
    s->rpos.store(s->wpos.load());
    s->played = 0;
    s->priming = true;
    s->paused = was;
}

/** 來源送完了：不要再等預先緩衝（短於 50 ms 的結尾也要送出去）。 */
JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_endOfStream(JNIEnv*, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    if (s) s->priming = false;
}

/** 串流還在跑（DAC 沒被拔掉、傳輸還在）。 */
JNIEXPORT jboolean JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_alive(JNIEnv*, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    if (!s) return false;
    // 資料傳輸全停、或超過 1 秒沒有任何一筆完成：串流已死（例如系統在我們接管後又把 DAC 搶回去）
    bool ok = !s->gone && s->outActive > 0 && nowMs() - s->lastOkMs < 1000;
    if (!ok && !s->deadLogged.exchange(true))
        LOGW("串流停了：%s、資料傳輸 %d 個、%lld ms 沒有完成、最後狀態 %d、最後重送錯誤 %s",
             s->gone ? "DAC 不見了" : "DAC 還在", s->outActive.load(), nowMs() - s->lastOkMs.load(),
             s->lastStatus.load(), libusb_error_name(s->lastSubmitErr.load()));
    return ok;
}

/** 取出還沒送出的資料（DAC 格式），清空環形緩衝區。閒置交還 DAC 前用，之後用 putRaw 放回去。 */
JNIEXPORT jbyteArray JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_takeQueued(JNIEnv* env, jobject, jlong handle) {
    Stream* s = fromHandle(handle)->s;
    if (!s) return env->NewByteArray(0);
    s->paused = true;
    std::this_thread::sleep_for(std::chrono::milliseconds(2));
    uint64_t r = s->rpos.load(), w = s->wpos.load();
    auto n = static_cast<jsize>(w - r);
    jbyteArray out = env->NewByteArray(n);
    size_t at = r % s->cap, first = std::min<size_t>(n, s->cap - at);
    env->SetByteArrayRegion(out, 0, first, reinterpret_cast<jbyte*>(s->ring.data() + at));
    if (static_cast<size_t>(n) > first) env->SetByteArrayRegion(out, first, n - first, reinterpret_cast<jbyte*>(s->ring.data()));
    s->rpos.store(w);
    return out;
}

/** 放回 takeQueued 取出的資料（同一個格式）。回傳放進去的位元組數。 */
JNIEXPORT jint JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_putRaw(JNIEnv* env, jobject, jlong handle, jbyteArray data) {
    Stream* s = fromHandle(handle)->s;
    if (!s) return 0;
    jsize len = env->GetArrayLength(data);
    uint64_t w = s->wpos.load(std::memory_order_relaxed);
    size_t space = s->cap - (w - s->rpos.load(std::memory_order_acquire));
    size_t n = std::min<size_t>(len, space);
    n -= n % s->frameBytes;
    size_t at = w % s->cap, first = std::min(n, s->cap - at);
    env->GetByteArrayRegion(data, 0, first, reinterpret_cast<jbyte*>(s->ring.data() + at));
    if (n > first) env->GetByteArrayRegion(data, first, n - first, reinterpret_cast<jbyte*>(s->ring.data()));
    s->wpos.store(w + n, std::memory_order_release);
    return static_cast<jint>(n);
}

// ---- 硬體音量（UAC2 feature unit，單位 1/256 dB）----

/** GET RANGE：回傳 {min, max, res}；讀不到回傳 null。[ch] 0 = master。 */
JNIEXPORT jintArray JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_volumeRange(JNIEnv* env, jobject, jlong handle, jint unit, jint ch) {
    Engine* e = fromHandle(handle);
    uint8_t b[2 + 6 * 8];
    int r = libusb_control_transfer(e->h, 0xA1, 0x02, (0x02 << 8) | ch, (unit << 8) | e->ctrlIf, b, sizeof(b), 1000);
    if (r < 8) { LOGW("音量範圍讀取失敗：%s", r < 0 ? libusb_error_name(r) : "太短"); return nullptr; }
    int n = b[0] | (b[1] << 8);
    auto v = [&](int off) { return static_cast<jint>(static_cast<int16_t>(b[off] | (b[off + 1] << 8))); };
    jint lo = v(2), hi = v(4), res = v(6);
    for (int i = 1; i < n && 2 + 6 * i + 6 <= r; i++) hi = std::max(hi, v(2 + 6 * i + 2));  // 多段：取整體最大
    jint vals[3] = {lo, hi, res};
    jintArray out = env->NewIntArray(3);
    env->SetIntArrayRegion(out, 0, 3, vals);
    return out;
}

JNIEXPORT jint JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_getVolume(JNIEnv*, jobject, jlong handle, jint unit, jint ch) {
    Engine* e = fromHandle(handle);
    return volumeCur(e->h, e->ctrlIf, unit, ch);
}

JNIEXPORT jboolean JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_setVolume(JNIEnv*, jobject, jlong handle, jint unit, jint ch, jint value) {
    Engine* e = fromHandle(handle);
    uint8_t b[2] = {static_cast<uint8_t>(value), static_cast<uint8_t>(value >> 8)};
    return libusb_control_transfer(e->h, 0x21, 0x01, (0x02 << 8) | ch, (unit << 8) | e->ctrlIf, b, 2, 1000) == 2;
}

JNIEXPORT jboolean JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_setMute(JNIEnv*, jobject, jlong handle, jint unit, jint ch, jboolean mute) {
    Engine* e = fromHandle(handle);
    uint8_t b[1] = {static_cast<uint8_t>(mute ? 1 : 0)};
    return libusb_control_transfer(e->h, 0x21, 0x01, (0x01 << 8) | ch, (unit << 8) | e->ctrlIf, b, 1, 1000) == 1;
}

JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_stop(JNIEnv*, jobject, jlong handle) {
    Engine* e = fromHandle(handle);
    std::lock_guard<std::mutex> g(e->lock);
    stopStream(e);
}

/** 停止串流、交還 DAC 給系統、釋放 libusb。 */
JNIEXPORT void JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_close(JNIEnv*, jobject, jlong handle) {
    Engine* e = fromHandle(handle);
    {
        std::lock_guard<std::mutex> g(e->lock);
        stopStream(e);
    }
    e->alive = false;
    if (e->events.joinable()) e->events.join();
    libusb_release_interface(e->h, e->streamIf);
    libusb_release_interface(e->h, e->ctrlIf);
    int ra = libusb_attach_kernel_driver(e->h, e->streamIf);
    int rc = libusb_attach_kernel_driver(e->h, e->ctrlIf);
    LOGI("交還 DAC（重新掛上系統驅動：串流 %s、控制 %s）", libusb_error_name(ra), libusb_error_name(rc));
    libusb_close(e->h);
    libusb_exit(e->ctx);
    delete e;
}

}  // extern "C"
