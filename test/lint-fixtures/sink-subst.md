# 工單：fixture subst

writes!:x

## 驗收

預期：fixture 判定

```sh
set -e
echo "$(grep -c x f)"
```
