# Windows：開機、斷網後自動連回 MCP

`scripts/windows/` 提供本機自癒：DevSpace 或 Cloudflare Tunnel 掛了就自動重啟。

| 檔案 | 作用 |
| --- | --- |
| `start-local.ps1` | 檢查本機 `/healthz` 與外網 `publicBaseUrl/healthz`，異常時重啟 `devspace serve` 與 `cloudflared tunnel run` |
| `start-local-hidden.vbs` | 無視窗執行同資料夾的 `start-local.ps1` |
| `install-autostart.ps1` | 註冊排程 `DevSpace-Local-Ensure`：登入時、每 5 分鐘、網路連線事件（延遲 20 秒） |

## 使用

1. 前置：`devspace` 與 `cloudflared` 已安裝，`~/.devspace/config.json` 已設 `publicBaseUrl`，Tunnel 已建立。
2. 執行 `powershell -ExecutionPolicy Bypass -File scripts\windows\install-autostart.ps1`。
3. Tunnel 名稱預設 `devspace-local`；不同請設環境變數 `DEVSPACE_TUNNEL_NAME`。

## 限制

- 排程以目前使用者的互動式工作階段執行：**重開機後要登入才會啟動**（不登入就啟動需改成「不論使用者是否登入」，Windows 會要求密碼，本腳本不處理）。
- 斷網由 cloudflared 自行重連；網路恢復後事件觸發立即補檢查，最久不超過 5 分鐘。
- 預設會放行 ChatGPT 與 Gemini（`oauth-redirect.googleusercontent.com` 等）的 OAuth 重新導向網域，比專案預設寬；不需要 Gemini 請先設好 `DEVSPACE_OAUTH_ALLOWED_REDIRECT_HOSTS`，腳本不會覆蓋已設的值。
- 重啟與跳過的原因會記在 `~/.devspace/ensure.log`。若 cloudflared 已裝成 Windows 服務，腳本不會另外啟動 tunnel。
- port 被非 devspace 行程佔用時不會強殺，只記錄。
