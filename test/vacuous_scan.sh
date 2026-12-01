#!/usr/bin/env bash
# 虛過防線掃描（P0-1）：找出「有否定斷言、卻沒有『真的跑過』前置斷言」的測試。
# 否定斷言＝斷言某件事不該發生（不存在/沒有/零/未/不得/為 0/空）。
# 前置斷言＝斷言執行證據存在（產物非空、pid 有值、日誌有標記、結果檔存在）。
# 規則來自 killgrace regression：runner 空跑時，否定斷言全部虛過。
# 啟發式掃描，輸出候選清單供人工判讀；零 token，可進 CI。
set -u
cd "$(dirname "$0")/.."
neg_re='不存在|沒有|未在|不得|不能|為 0|零呼叫|-z "|\-z \$|empty|! -e|! -f|still alive'
pos_re='非空|真的有|存在|已產生|-s "|-s \$|-n "\$|-e "|-f "|有 why|有 行|written|got . want|產物'
printf 'file\tneg\tpos\tverdict\n'
for f in test/*_test.sh; do
  neg=$(grep -cE "$neg_re" "$f")
  pos=$(grep -cE "$pos_re" "$f")
  verdict=ok
  if [ "$neg" -gt 0 ] && [ "$pos" -eq 0 ]; then verdict='RISK: 有否定斷言但無執行證據斷言'; fi
  printf '%s\t%s\t%s\t%s\n' "$f" "$neg" "$pos" "$verdict"
done
