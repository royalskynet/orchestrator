# 工單：fixture cond

writes!:x

## 驗收

預期：fixture 判定

```sh
set -e
if grep -q x f; then echo yes; fi
```
