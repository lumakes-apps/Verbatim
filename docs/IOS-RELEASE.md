# Verbatim iOS 發版規劃

2026-12-26。iOS 版目前只裝在自己的 iPhone 上，這份整理「能不能發、怎麼發」。

## 一、現況：免費帳號，只能自己用

現在用 Xcode 的免費個人團隊（Personal Team）簽章，限制：

- **描述檔 7 天到期**：到期後 App 打不開，要重新編譯安裝（`ios/dev/install-device.sh`）。2026-12-26 裝的這份 2027-01-02 到期。
- **每台裝置最多 3 個這種 App**（香譜＋Verbatim 已經佔 2 個）。
- **只能裝在自己的裝置**，不能給別人，也不能用 TestFlight、App Store。

## 二、三條路

| | 費用 | 誰能用 | 麻煩的地方 |
|---|---|---|---|
| **A. 維持免費帳號** | 0 | 只有自己 | 每 7 天要重裝；可以照香譜做每晚自動重裝（LaunchAgent 跑 `install-device.sh`，iPhone 要接著線或在同一個 Wi-Fi） |
| **B. 付費 Apple Developer Program** | US$99／年 | TestFlight 最多 10,000 人；App Store 所有人 | 第一個 TestFlight 外部測試版要過 Apple 審查，每個 build 90 天到期；上架要準備下面第三節的東西 |
| C. 側載工具（SideStore／AltStore） | 0 | 自己、願意自己設定的人 | 社群工具，靠免費帳號在手機上自動續簽，要額外設定、Apple 改規則就可能失效；不建議當正式管道 |

歐盟的替代市集只限歐盟地區，不適用。

背景播放、鎖定畫面控制兩種帳號都可以（只要 Info.plist 的背景模式）；CarPlay 要付費帳號，還要另外向 Apple 申請音訊 App 權限。

**付費的附帶好處**：同一個會員也能拿到 Developer ID 憑證，Mac 版就能簽章＋公證，下載的人不用再到「系統設定 → 隱私權與安全性」按「仍要打開」（見 `scripts/release.sh` 開頭的說明）。描述檔效期也變成一年。

## 三、走 B（TestFlight／App Store）之前要處理的事

1. **授權**：GPL-3.0 和 App Store 的使用條款互相衝突（FSF 的立場；2011 年 VLC 因為貢獻者抗議被下架）。目前所有 commit 都是同一位作者、iOS 版沒有用第三方套件（Feishin 只參考介面，沒有複製程式碼），著作權人可以自己上架；但之後如果收別人的貢獻，要先請貢獻者同意（CLA），或在授權裡加 App Store 例外條款。
2. **名稱**：App Store 上的名稱不能重複，而且「Verbatim」也是儲存媒體品牌，App Store 上已經有 Verbatim 公司的 App。上架名稱建議加區隔（例如「原音 Verbatim：Navidrome 播放器」），正式送審前要再查名稱和商標。
3. **說法要照實**：iOS 一定經過系統混音器，不能說 bit-perfect（審查準則 2.3 要求描述正確）。改成「要求原始檔、取樣率跟著每首歌切換、顯示完整訊號路徑」。
4. **隱私**：要有隱私權政策網址；App 不收集資料，隱私標籤填「未收集資料」。加密出口已經宣告 `ITSAppUsesNonExemptEncryption = NO`（只用 HTTPS）。
5. **審查用的伺服器**：審查人員要能登入，提供 demo.navidrome.org（demo／demo）或自架的測試帳號。
6. **權限說明與音訊串流**：區域網路權限（`NSLocalNetworkUsageDescription`，Mac 版已有文字可沿用）；審查準則 5.2.3：只播放使用者自己伺服器上的音樂，App 內不提供任何音樂來源。
7. **還沒定案的設定**：Bundle ID、App 名稱、最低 iOS 版本（`docs/IOS-PLAN.md` 第十二節）。上架後 Bundle ID 就不能改。
8. **素材**：App 圖示、各尺寸截圖、App Store 文案。

## 四、建議

1. **現在先走 A**：做每晚自動重裝，不用每週手動重裝。先在 iPhone＋USB DAC 上把取樣率切換驗完，這是 iOS 版最大的風險（`docs/IOS-PLAN.md`）。
2. **確定 iOS 版值得給別人用，再付費走 B**：先開 TestFlight 給少數人試，穩定了再上架。付費可以同時解決 Mac 版的公證。
