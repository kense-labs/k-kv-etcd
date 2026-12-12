# 有限域契约验证

- 实现提交 `95c91768adf9960bff63ac7abca7aa3656130cdf`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为纯 K etcd v3 客户端，调用方持有可信明文连接。每次 unary 使用新连接，支持单键写删、按键的修改修订号条件创建更新删除并在失败时查询同键、按第一个键的修改版本比较后原子写两个键、压实和单页范围查询。每次 Watch 独占一个连接，固定 ID 1，使用单独的空缓冲区，收到非零返回后关闭并丢弃流。单键事件和删除按修改版本推进，过期后由 refresh 按 Range 头修订重建，再从下一修订恢复。游标和值只在整条验证通过后更新。Entry 引用对应 raw 字节区，范围最多 256 项，不接收 more=true。unary 请求至多 16379 字节、响应至多 65530 字节，Watch 单消息至多 4 MiB。支持读取成员状态并按顺序切换至多 32 个明文端点，核对 Range 集群标识、最低任期与修订号。仅对读取尝试切换，失败保留输出。未覆盖 TLS、认证、租约、多路复用、分片事件、任意事务、分页和自动重连。写入遇到超时或坏回复时须重新读取确认。
- [独立判据及枚举](model.k) 生成 1938 个观察值，期望为真的有 77 个，为假的有 1861 个。
- 输入边界为保留 210 个 WatchResponse 观察。新增三种先前修订、四种头修订、四种键修订、七类报文的 336 项范围检查，以及两种流状态、三种先前修订和八种消息的 48 项 Watch 检查。TLC 范围从 209、210 增至 593、594。回环另验跨帧和合并消息、半关闭及截断。模型未证明外部 etcd 原子性、持久性、HTTP/2 调度或恢复时序。保留上述 594 项。新增两类写删操作、三个预期键版本、三个客户端修订下界、四个响应修订和十二种报文组合的 864 项检查。边界增加至 1457、1458。检查错误回复保持输出及区分比较失败，未证明服务端并发线性一致性。保留上述 1458 项，另验三种集群标识、四个任期、四个修订和七种单键回复共 336 项，以及三个提交索引、三个应用索引、两种角色和八种成员状态共 144 项。边界增至 1937、1938。未证明 Raft 选举、故障检测、全局时限或真实服务端调度。
- 契约文件 SHA-256 为 `5308b47c68f9e7a241228740e8241a6564528b572f9e4768dac6cd93d70e8a18`。

## 结果

```text
states: 3875 generated, 1938 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1937 Evaluate=1937
VERDICT: PASS
states: 3877 generated, 1939 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1938 Evaluate=1938
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `if id.cluster != point.cluster { return 2; }` 改为 `if id.cluster == 0 { return 2; }` 后，第 1490 号观察值出现反例。预期 0，实际 1，后置条件 0。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
