// Verbatim USB 音訊驅動（USB 獨占模式）。
// 第 1 階段：接管 UAC2 DAC、設定時脈、以非同步回饋送靜音，量 DAC 實際消耗速度。
// 只用 libusb 的公開 API；Android 免 root 的用法：NO_DEVICE_DISCOVERY + libusb_wrap_sys_device(fd)。

#include <jni.h>
#include <android/log.h>
#include <libusb.h>

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#define TAG "UsbExclusive"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)

namespace {

constexpr int OUT_TRANSFERS = 4;
constexpr int OUT_PACKETS = 64;  // high-speed：每個 microframe 一個封包，64 個 = 8 ms
constexpr int FB_TRANSFERS = 2;
constexpr int FB_PACKETS = 8;

struct Stream {
    libusb_device_handle* h = nullptr;
    int epOut = 0, epFb = 0, fbPacket = 4;
    int frameBytes = 0, maxFrames = 0, rate = 0;
    double nominal = 0;  // 每個 microframe 的名目取樣數

    std::atomic<bool> running{true};
    std::atomic<int> active{0};
    std::atomic<long long> sentFrames{0};
    std::atomic<long long> packetErrors{0};

    // 以下只在事件執行緒（callback）裡讀寫
    double fb = 0;      // 目前的回饋值（每 microframe 取樣數）
    double acc = 0;     // 小數累積
    int fbShift = 99;   // 回饋格式的位移（自動偵測）
    double fbSum = 0, fbMin = 1e9, fbMax = 0;
    long fbN = 0;
};

std::string fmt(const char* f, ...) {
    char buf[512];
    va_list ap;
    va_start(ap, f);
    vsnprintf(buf, sizeof buf, f, ap);
    va_end(ap);
    return buf;
}

void LIBUSB_CALL onOut(libusb_transfer* x) {
    auto* s = static_cast<Stream*>(x->user_data);
    if (x->status == LIBUSB_TRANSFER_COMPLETED) {
        long long frames = 0;
        for (int i = 0; i < x->num_iso_packets; i++) {
            if (x->iso_packet_desc[i].status != LIBUSB_TRANSFER_COMPLETED) s->packetErrors++;
            else frames += x->iso_packet_desc[i].length / s->frameBytes;
        }
        s->sentFrames += frames;
    }
    if (!s->running || x->status == LIBUSB_TRANSFER_CANCELLED || x->status == LIBUSB_TRANSFER_NO_DEVICE) {
        s->active--;
        return;
    }
    // 照 DAC 的回饋決定每個封包送幾個取樣（44.1k 約 5 或 6 個交替）
    int total = 0;
    for (int i = 0; i < x->num_iso_packets; i++) {
        s->acc += s->fb;
        int n = static_cast<int>(s->acc);
        s->acc -= n;
        if (n > s->maxFrames) n = s->maxFrames;
        x->iso_packet_desc[i].length = n * s->frameBytes;
        total += n * s->frameBytes;
    }
    x->length = total;  // 緩衝區一直是 0 → 靜音
    if (libusb_submit_transfer(x) != 0) s->active--;
}

void LIBUSB_CALL onFeedback(libusb_transfer* x) {
    auto* s = static_cast<Stream*>(x->user_data);
    if (x->status == LIBUSB_TRANSFER_COMPLETED) {
        for (int i = 0; i < x->num_iso_packets; i++) {
            auto& d = x->iso_packet_desc[i];
            if (d.status != LIBUSB_TRANSFER_COMPLETED || d.actual_length < 3) continue;
            const unsigned char* b = libusb_get_iso_packet_buffer_simple(x, i);
            uint32_t v = b[0] | (b[1] << 8) | (b[2] << 16) | (d.actual_length >= 4 ? (uint32_t)b[3] << 24 : 0);
            double raw = v / 65536.0;
            if (s->fbShift == 99) {  // 有的 DAC 用每 ms、有的用 10.14 格式：找最接近名目值的位移
                for (int sh = -4; sh <= 4; sh++) {
                    double t = std::ldexp(raw, sh);
                    if (std::fabs(t / s->nominal - 1) < 0.1) { s->fbShift = sh; break; }
                }
                if (s->fbShift == 99) continue;
            }
            double f = std::ldexp(raw, s->fbShift);
            if (std::fabs(f / s->nominal - 1) > 0.05) continue;  // 明顯不合理的值不採用
            s->fb = f;
            s->fbSum += f; s->fbN++;
            if (f < s->fbMin) s->fbMin = f;
            if (f > s->fbMax) s->fbMax = f;
        }
    }
    if (!s->running || x->status == LIBUSB_TRANSFER_CANCELLED || x->status == LIBUSB_TRANSFER_NO_DEVICE) {
        s->active--;
        return;
    }
    if (libusb_submit_transfer(x) != 0) s->active--;
}

bool claim(libusb_device_handle* h, int iface, std::vector<std::string>& out) {
    // Kotlin 端已用 UsbDeviceConnection.claimInterface(force = true) 卸下系統驅動並 claim；
    // 同一個 fd 再 claim 一次會直接成功。Android 不讓 App 問介面上掛的是哪個驅動（GETDRIVER），
    // 所以不靠 libusb_kernel_driver_active 判斷。
    int r = libusb_claim_interface(h, iface);
    if (r != 0) { out.push_back(fmt("claim 介面 #%d 失敗：%s", iface, libusb_error_name(r))); return false; }
    return true;
}

int release(libusb_device_handle* h, int iface) {
    libusb_release_interface(h, iface);
    return libusb_attach_kernel_driver(h, iface);  // 交還給系統
}

std::string rangesOf(libusb_device_handle* h, int clock, int ctrlIf) {
    unsigned char head[2];
    uint16_t idx = (clock << 8) | ctrlIf;
    if (libusb_control_transfer(h, 0xA1, 0x02, 0x0100, idx, head, 2, 1000) < 2) return "查詢失敗";
    int n = head[0] | (head[1] << 8);
    std::vector<unsigned char> buf(2 + n * 12);
    int got = libusb_control_transfer(h, 0xA1, 0x02, 0x0100, idx, buf.data(), buf.size(), 1000);
    std::string r;
    for (int k = 0; k < n && 2 + k * 12 + 8 <= got; k++) {
        auto u32 = [&](int i) { return buf[i] | (buf[i + 1] << 8) | (buf[i + 2] << 16) | ((uint32_t)buf[i + 3] << 24); };
        uint32_t lo = u32(2 + k * 12), hi = u32(6 + k * 12);
        if (!r.empty()) r += ", ";
        r += lo == hi ? fmt("%u", lo) : fmt("%u–%u", lo, hi);
    }
    return r;
}

int currentRate(libusb_device_handle* h, int clock, int ctrlIf) {
    unsigned char b[4];
    if (libusb_control_transfer(h, 0xA1, 0x01, 0x0100, (clock << 8) | ctrlIf, b, 4, 1000) < 4) return -1;
    return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24);
}

std::string silenceTest(int fd, int ctrlIf, int streamIf, int alt, int epOut, int epFb, int clock,
                        int rate, int subslot, int channels, int maxPacket, int seconds) {
    std::vector<std::string> out;
    auto log = [&](const std::string& line) { LOGI("%s", line.c_str()); out.push_back(line); };

    libusb_context* ctx = nullptr;
    libusb_set_option(nullptr, LIBUSB_OPTION_NO_DEVICE_DISCOVERY);
    int r = libusb_init(&ctx);
    if (r != 0) return fmt("libusb_init 失敗：%s", libusb_error_name(r));
    libusb_device_handle* h = nullptr;
    r = libusb_wrap_sys_device(ctx, (intptr_t)fd, &h);
    if (r != 0 || !h) { libusb_exit(ctx); return fmt("libusb_wrap_sys_device 失敗：%s", libusb_error_name(r)); }

    bool ctrlClaimed = claim(h, ctrlIf, out);
    bool streamClaimed = ctrlClaimed && claim(h, streamIf, out);
    if (streamClaimed) {
        log("已接管 DAC（控制介面 #" + std::to_string(ctrlIf) + "、串流介面 #" + std::to_string(streamIf) + "）");
        log("時脈支援的取樣率：" + rangesOf(h, clock, ctrlIf));
        log(fmt("接管前時脈：%d Hz", currentRate(h, clock, ctrlIf)));

        libusb_set_interface_alt_setting(h, streamIf, 0);
        unsigned char req[4] = {(unsigned char)rate, (unsigned char)(rate >> 8), (unsigned char)(rate >> 16), (unsigned char)(rate >> 24)};
        r = libusb_control_transfer(h, 0x21, 0x01, 0x0100, (clock << 8) | ctrlIf, req, 4, 1000);
        log(fmt("設定時脈 %d Hz：%s", rate, r == 4 ? "成功" : libusb_error_name(r)));
        r = libusb_set_interface_alt_setting(h, streamIf, alt);
        log(fmt("切到 alt %d：%s", alt, r == 0 ? "成功" : libusb_error_name(r)));
        int cur = currentRate(h, clock, ctrlIf);
        log(fmt("DAC 回報時脈：%d Hz", cur));

        if (r == 0) {
            Stream s;
            s.h = h; s.epOut = epOut; s.epFb = epFb; s.rate = rate;
            s.frameBytes = subslot * channels;
            s.maxFrames = maxPacket / s.frameBytes;
            s.nominal = rate / 8000.0;
            s.fb = s.nominal;

            std::thread events([&] {
                timeval tv{0, 100000};
                while (s.running || s.active > 0) libusb_handle_events_timeout_completed(ctx, &tv, nullptr);
            });

            std::vector<libusb_transfer*> xfers;
            std::vector<std::vector<unsigned char>> bufs;
            bufs.reserve(OUT_TRANSFERS + FB_TRANSFERS);
            for (int k = 0; k < FB_TRANSFERS && epFb; k++) {
                bufs.emplace_back(s.fbPacket * FB_PACKETS, 0);
                auto* x = libusb_alloc_transfer(FB_PACKETS);
                libusb_fill_iso_transfer(x, h, epFb, bufs.back().data(), bufs.back().size(), FB_PACKETS, onFeedback, &s, 1000);
                libusb_set_iso_packet_lengths(x, s.fbPacket);
                xfers.push_back(x);
                if (libusb_submit_transfer(x) == 0) s.active++;
                else log("回饋端點送出失敗");
            }
            for (int k = 0; k < OUT_TRANSFERS; k++) {
                bufs.emplace_back(maxPacket * OUT_PACKETS, 0);
                auto* x = libusb_alloc_transfer(OUT_PACKETS);
                libusb_fill_iso_transfer(x, h, epOut, bufs.back().data(), 0, OUT_PACKETS, onOut, &s, 1000);
                int total = 0;
                for (int i = 0; i < OUT_PACKETS; i++) {
                    s.acc += s.nominal;
                    int n = (int)s.acc;
                    s.acc -= n;
                    x->iso_packet_desc[i].length = n * s.frameBytes;
                    total += n * s.frameBytes;
                }
                x->length = total;
                xfers.push_back(x);
                int sr = libusb_submit_transfer(x);
                if (sr == 0) s.active++;
                else log(fmt("資料端點送出失敗：%s", libusb_error_name(sr)));
            }

            using clk = std::chrono::steady_clock;
            auto t0 = clk::now();
            long long f0 = 0;
            auto mark = t0;
            for (int sec = 1; sec <= seconds && s.active > 0; sec++) {
                std::this_thread::sleep_for(std::chrono::seconds(1));
                if (sec == 2) { t0 = clk::now(); f0 = s.sentFrames; }  // 前 2 秒當暖機
                if (sec > 2 && sec % 5 == 0) {
                    double dt = std::chrono::duration<double>(clk::now() - t0).count();
                    LOGI("第 %d 秒：送出速度 %.1f Hz，回饋 %.4f 取樣/microframe，錯誤封包 %lld",
                         sec, (s.sentFrames - f0) / dt, s.fb, (long long)s.packetErrors);
                }
                (void)mark;
            }
            double dt = std::chrono::duration<double>(clk::now() - t0).count();
            double sentRate = (s.sentFrames - f0) / dt;

            s.running = false;
            for (auto* x : xfers) libusb_cancel_transfer(x);
            for (int i = 0; i < 50 && s.active > 0; i++) std::this_thread::sleep_for(std::chrono::milliseconds(20));
            events.join();
            for (auto* x : xfers) libusb_free_transfer(x);

            log(fmt("送了 %.1f 秒靜音：實際速度 %.1f Hz（×%.5f）", dt, sentRate, sentRate / rate));
            if (s.fbN > 0) {
                log(fmt("DAC 回饋：平均 %.2f Hz，範圍 %.2f–%.2f Hz（格式位移 %d，%ld 筆）",
                        s.fbSum / s.fbN * 8000, s.fbMin * 8000, s.fbMax * 8000, s.fbShift, s.fbN));
            } else {
                log("沒有收到可用的回饋值（用名目速度送）");
            }
            log(fmt("錯誤封包：%lld", (long long)s.packetErrors));
        }
        libusb_set_interface_alt_setting(h, streamIf, 0);
    }
    int ra = streamClaimed ? release(h, streamIf) : 0;
    int rc = ctrlClaimed ? release(h, ctrlIf) : 0;
    log(fmt("已把 DAC 交還給系統（重新掛上系統驅動：串流 %s、控制 %s）",
            ra == 0 ? "成功" : libusb_error_name(ra), rc == 0 ? "成功" : libusb_error_name(rc)));
    libusb_close(h);
    libusb_exit(ctx);

    std::string all;
    for (auto& l : out) { if (!all.empty()) all += "\n"; all += l; }
    return all;
}

}  // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_com_lumakes_verbatim_playback_usb_UsbAudioNative_silenceTest(
    JNIEnv* env, jobject, jint fd, jint ctrlIf, jint streamIf, jint alt, jint epOut, jint epFb, jint clock,
    jint rate, jint subslot, jint channels, jint maxPacket, jint seconds) {
    std::string r = silenceTest(fd, ctrlIf, streamIf, alt, epOut, epFb, clock, rate, subslot, channels, maxPacket, seconds);
    return env->NewStringUTF(r.c_str());
}
