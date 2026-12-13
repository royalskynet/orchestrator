# 工單：fixture clean

writes!:x

## 驗收

預期：fixture 判定

```sh
set -e
grep -q x f
test -f y
```
