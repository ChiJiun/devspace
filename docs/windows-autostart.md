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
- 腳本預設設定 `DEVSPACE_TRUST_TOOL_CALLS=1`，不需要請自行從 `start-local.ps1` 移除。
