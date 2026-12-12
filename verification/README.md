# 有限域契约验证

- 实现提交 `7a32ba5a94659c16bba685f624e644153342586b`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为消费已由调用方分流的 etcd v3 单键 WatchResponse protobuf，按严格递增的修改版本原子更新值、存在标志和游标。限制 4 MiB，拒绝分片、压缩历史、取消、错键及重复版本。只解析所需字段，不验证全部元数据，不执行网络请求、范围查询、写事务或持久化恢复。
- [独立判据及枚举](model.k) 生成 210 个观察值，期望为真的有 15 个，为假的有 195 个。
- 输入边界为旧版本 0–4，新版本 0–5，正常及错误 watch ID、错键、截断、取消、分片和坏尾事件。另测空值、删除、过期事件与批次失败回滚。
- 契约文件 SHA-256 为 `e4d09ed39ffaca15a8b3844437a8036fcfc696c2db1a07cafe130aa88cf7aaa9`。

## 结果

```text
states: 419 generated, 210 distinct, 0 left on queue, depth 2
actions (times enabled): Done=209 Evaluate=209
VERDICT: PASS
states: 421 generated, 211 distinct, 0 left on queue, depth 2
actions (times enabled): Done=210 Evaluate=210
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `revision <= next` 改为 `revision < next` 后，第 0 号观察值出现反例。预期 0，实际 1，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
