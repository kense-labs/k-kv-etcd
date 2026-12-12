# 一致性键值服务接口草案

建议导入名为 `kv_etcd`。以下为讨论用伪签名，未承诺 K ABI。

```text
watch_key(input, options) -> Result
etcd_diagnostic(error) -> Diagnostic
```

| 契约 | 含义 |
| --- | --- |
| 输入 | 键与读写操作，首个夹具使用「为一致性键值服务构造最小有效键与读写操作，调用 watch_key。对照组覆盖覆盖写、空值和不存在的键」 |
| 成功 | 返回值和版本信息，可按[验收用例](ACCEPTANCE.md)复核 |
| 失败 | 保留错误分类和出错上下文。失败批次不可部分可见 |
| 生命周期 | 调用方持有输入。跨调用保存的数据须显式复制或转移所有权 |

## 单键条件事务

`compare_key(fd, key, expected, value, remove, ms, revision)` 在调用方新建的可信明文连接上执行一次 Txn。expected 取键的修改修订号，不能直接使用全局响应头的修订号。expected 为 0 时仅在键不存在时创建，正数时只允许覆盖对应版本。删除须传正数、空值和 remove=true。键为 1 至 4096 字节，完整请求至多 16379 字节。成功分支写入或删除该键，失败分支查询同一键，兼容 Kine v0.17.9 和 etcd v3.7.4-k3s1 的请求形式。

revision 是调用方允许的最低响应修订号。成功返回 0 并更新 revision，删除还要求删除数为 1。经核对的比较失败返回 7，旧回复返回 5，参数或报文错误返回 1，传输或服务错误返回 6。所有非零返回均保留 revision。调用方关闭连接，比较失败后按需重新读取键。超时和损坏回复无法确定服务端是否已提交，应先读取确认。

`encode_compare` 和 `decode_compare` 分别用于构造请求和检查响应。仅覆盖固定的单键条件操作，未支持租约绑定或通用嵌套事务。

## 成员状态与多端点读取

`member_status(fd, ms, out)` 在新连接上调用 Maintenance/Status。调用方关闭连接。结果 Status 包含 64 位无符号集群、成员、主节点标识，任期、提交和已应用索引，以及学习者标志。仅接受主节点已知、无错误字段、任期一致、已应用索引在 1 至提交索引之间的回复。状态是单成员的观测，无法单独证明存在多数或主节点仍然可用。

`read_cluster(nodes, key, ms, point, value)` 依次访问 1 至 32 个可信明文 Endpoint。调用方预先在 ReadPoint.cluster 指定非零集群标识，term 和 revision 是允许的最小任期和修订号。每个端点各尝试一次普通线性一致 Range。每次连接和每次 RPC 分别使用 ms 毫秒上限，整个调用没有统一时限。库负责关闭这些连接。不会重试写入。

成功时发布成员、任期、响应修订号、键的修改修订号和从零开始的端点下标，替换 value。modified 为 0 表示键不存在，正数且 value 为空表示空值。所有端点均失败时保留 point 和 value，返回最后一次已解码候选的错误码。没有可解码响应时返回 6，输入非法返回 1。集群标识仅用于检查意外混用，不能替代 TLS 和对端认证。

### 成员管理

每次调用 `membership_rpc(fd, method, id, peer, ms, view)` 使用到可信集群的新明文连接。先用 MemberList、ID 0 和空地址取得线性一致的列表。可预置 view.source.cluster 拒绝其他集群的回复。回复校验发生在请求发送之后，调用方须事先确认目标。失败保留原视图，结果不明时重新查询，避免盲目重试变更。

MemberAdd 用 ID 0 和一个新 peer URL 添加学习者，成功后读取 view.added。MemberUpdate 用现有 ID 和一个 URL 替换 peer 地址。MemberPromote 和 MemberRemove 用现有 ID 和空地址。客户端拒绝晋升未命名的学习者或移除最后一个投票者，追赶进度由服务端裁定。最多 32 个成员，每个成员各 4 个 peer 和 client URL。地址仅检查 HTTP(S) 结构和显式端口，不做 DNS 规范化。

`move_leader(fd, current, target, ms, view)` 由当前主节点发往另一个投票者。成功后需重新读取各节点 Status 确认交接。
