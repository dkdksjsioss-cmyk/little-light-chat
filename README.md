# 微光聊天室 V3（雲端版）

這是一份可部署到 GitHub Pages + Supabase 的完整起始專案。它包含登入、雲端聊天室、雙人/群組房間、邀請連結、即時訊息、自訂背景、預約訊息及按每位成員讀取時間計算的 24 小時訊息可見期限。

## 重要：先設定 Supabase

1. 在 Supabase 建立一個新 Project。
2. 打開 SQL Editor，將 `supabase/schema.sql` 全部貼上執行。
3. 到 Project Settings / API Keys，複製 Project URL 和 **Publishable key**（舊專案可能稱 anon key）。
4. 打開 `index.html`，找到最前面的 `const CONFIG`，填入：
   - `url`: Project URL
   - `key`: Publishable key
5. **絕對不要把 Secret key / service_role key 放進 index.html，也不要傳給任何人。**
6. 在 Authentication > URL Configuration，將 Site URL 設為你的 GitHub Pages 網址：
   `https://dkdksjsioss-cmyk.github.io/little-light-chat/`
   並將同一網址加入 Redirect URLs（如有使用郵件驗證）。
7. 確認 Supabase Auth 的 Email provider 已啟用。
8. 將 `index.html` 上傳到 GitHub 專案根目錄，覆蓋舊版。GitHub Pages 設定維持 `main` / `/(root)`。

## 功能與目前限制

- 使用電子郵件 + 密碼建立帳號與登入。
- 建立雙人或群組聊天室；建立者可複製邀請連結，已登入的人可透過連結加入。
- 訊息透過 Supabase Realtime 同步。
- 每位成員第一次打開聊天室時，未讀訊息會寫入自己的 read_at；讀取滿 24 小時後，資料庫 RLS 不再向該成員提供該訊息。群組成員各自計時。
- 預約訊息由 Postgres Cron 每分鐘執行一次；因此發送時間通常會有最多約一分鐘的排程延遲。
- 自訂背景顏色會同步到聊天室。
- 頭像先使用表情符號，避免第一版還要處理圖片儲存權限。
- 目前沒有推播通知、圖片/檔案傳送、封鎖/檢舉、管理員審核及端對端加密。
- 訊息 24 小時可見期限是應用層規則，不是端對端加密或保證資料從所有備份立即物理抹除。資料庫記錄仍可能保留到管理清理；不要把它當成安全/私密通訊工具。
- 邀請連結有效 7 天，最多 30 次使用。任何拿到連結且登入的人都可能加入，請只分享給信任的人。

## 排程檢查

Supabase Dashboard > Integrations > Cron，確認 `guang-chat-send-scheduled-messages` 已建立並有成功執行紀錄。若 SQL 重跑時顯示 job name already exists，請先在 Cron 頁面移除舊 job 再重跑排程區塊。

## 部署後測試順序

1. 用自己的電子郵件註冊並登入。
2. 建立「測試雙人聊天室」。
3. 複製邀請連結；用另一個帳號登入另一個瀏覽器/裝置加入。
4. 兩邊互傳訊息，確認即時同步。
5. 測試背景顏色。
6. 設定一則 2–3 分鐘後的預約訊息，確認 Cron 送出。
7. 測試讀取期限時，請用測試資料；不要拿重要對話做測試。

## 安全提醒

Publishable/anon key 可放前端，安全性依賴 SQL 中的 Row Level Security。不要公開任何 Secret/service_role key。正式公開給多人使用前，建議再完成安全測試、濫用防護、資料保留政策與備份策略。
