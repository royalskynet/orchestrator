# 工單：fixture quoted

writes!:x

## 驗收

預期：fixture 判定

```sh
set -e
echo "grep -q fake"
# ! test -f x
grep -q real file
```
