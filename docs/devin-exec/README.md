# devin-exec

Devin CLI 的派工執行人：把一張工單交給 `devin -p` 做完，用檔案指紋判斷它有沒有真的動手（沒改檔判 NOCHANGE，回問句判 ASKED）。

```bash
devin-exec help                      # 工單規則，派前先看
cd REPO && devin-exec -f task.md     # 單張直跑
bash test/devin_exec_test.sh         # 17 個案例，全程假 devin
```

`devin-exec help` 是工單規則的單一正本：三步流程、工單格式、12 條派前自查、結果怎麼讀。每條自查都對應一次實際退件；新增規則要附退件實例。

`executor-rules.md` 要放在 `bin/` 的上一層才會被讀到。help 提到的 `wo-new`、`wo-verify`、`dcq` 在 `orchestrator`，`ds-dispatch.sh` 在 ds-claude skill；單張直跑不需要它們。

設計理由（為什麼判 NOCHANGE、指紋怎麼算、各門檻的來由）在 `DESIGN.md`。`DEVIN_EXEC_RULES=<檔>` 可換掉執行人規則檔。

## 正本與同步

這個 repo 是唯一正本。`orchestrator/bin/devin-exec` 是逐位元相同的副本（dcq 實際呼叫的那份），`~/.local/bin/devin-exec` 是指向 orchestrator 的連結。改完並通過測試後同步：

```bash
O=~/dev/orchestrator; cp bin/devin-exec $O/bin/devin-exec.new && mv $O/bin/devin-exec.new $O/bin/devin-exec   # 先寫新檔再改名，佇列執行中也安全
cmp bin/devin-exec $O/bin/devin-exec
```
