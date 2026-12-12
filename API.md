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

## Maintenance/Snapshot

snapshot_stream(fd, ms, limit, out, receipt) 在调用者提供的独立、可信明文连接上请求 etcd v3 快照，调用后由调用者关闭连接。out 必须为空。成功时一次性交付数据页和末尾 32 字节 SHA-256。save_snapshot(fd, ms, limit, path, receipt) 在同样的检查后原子替换文件。发布失败不修改回执。使用独占的目标路径。

limit 为 4096 至 67108864 字节的数据上限，不含摘要。ms 为 1–60000 毫秒的网络期限。限 4096 字节页、每块至多 32768 字节、最多 16384 个数据块和 65536 个 HTTP/2 帧。整份快照在内存中暂存。仅接受未压缩的 gRPC 消息。检查剩余长度递减、版本一致、独立的 SHA-256 消息和 grpc-status 为零的结束头。错误 10 表示快照不完整或字段矛盾，11 表示摘要不符，12 表示文件发布失败。

Snapshot.bytes 不含摘要，chunks 不含摘要消息，version 来自服务端上报的存储版本。snapshot_chunk 只更新暂存区，sealed 仅表示摘要已核对，必须继续检查 gRPC 结束状态。摘要来自同一连接，只能检查完整性。调用者须另行保证来源可信。没有验证 bbolt 全部页结构或直接生成 etcd 成员目录。

## etcd Lease 服务

每次调用传入新的可信明文 HTTP/2 连接 fd，网络期限 ms 为 1–60000 毫秒，调用后由调用方关闭。lease_grant(fd, id, ttl, ms, state) 请求 1–9000000000 秒，id 为 0 时由服务端分配，否则为正 i64。put_leased(fd, key, value, id, ms, revision) 写入并绑定，返回修改后的修订号。lease_keep_alive(fd, id, ms, state) 每次仅在双向流中发送一条请求并半关闭，需调用方负责调度。lease_revoke(fd, id, ms, state) 撤销租约。

lease_ttl(fd, id, ms, state, rows, raw) 返回剩余秒数、授予时长和所绑定键。LeaseKey 的 [start, stop) 为 raw 中的键区间，顺序由服务端决定。至多 256 个互异的非空键，每个至多 4096 字节，响应上限 65530 字节。查询得到 ttl 为 0 仍可表示存在，-1 表示不存在。续租响应的 0 表示不存在。Lease.exists 只表示本次服务端报告的状态。

state.source.cluster 非零时要求响应来自该集群。这项检查发生在发送之后，不能阻止对错误端点的写入。返回 0 代表收到合法响应，1 表示非法输入或报文，2 表示响应集群不符，6 表示 RPC 失败。失败保留原输出，写操作可能已生效，重试前须查询。无 TLS、自动续租或跨 RPC 原子性保证。

## 共享双向续租流

创建一个指定非零集群 ID 的 Keeper 和 1–256 个 Renewal。初始 Renewal 只填写不同的正 id。以固定顺序提供 1–32 个受信 Endpoint，所有连接和续租均使用同一个 Keeper，单线程独占且不得复制。结束时调用 close_keeper，释放其拥有的 TCP 连接。再次关闭无副作用。

next_renewal(nodes, ms, keeper, items) 等待最早的续租时刻并确认一次续租，同刻按输入顺序处理。renew_batch(nodes, ms, keeper, items, steps) 连续执行 1–1000000 次，在首个错误返回，保留已确认进度。两者都阻塞调用线程，ms 是单次建连或请求的 1–60000 毫秒期限，另计调度等待。成功确认一次后，count 加一，due 与 expires 分别是发送前的单调毫秒时间加授予期限的三分之一及完整期限。时间只适用于当前进程，不要跨重启重放。首次成功前无本地时限保证。

同一条 HTTP/2 流上每次仅有一个待确认请求。断线、流帧错误或任期回退后关闭连接，轮询提供的节点，每步最多尝试两轮加一次。仅在集群、租约 ID、成员、任期和期限符合条件时更新对应项。返回 13 表示租约不存在或已错过保守期限，停止批次并重新核对。其他失败也不能推断服务端未收到请求。重试不会自动创建新租约。只有收到响应才能核对集群 ID，调用方须确保端点可信。未提供 TLS、后台线程、调度延迟上界或任意网络分区下的存活保证。

## 双向 TLS 上的 gRPC

每次调用前建立新 TCP 连接 fd，返回后由调用方关闭。Credentials 按顺序借用服务端小写 DNS 名或 IPv4 字面量、端口、信任根、客户端证书 DER、客户端密钥及可信 UTC 时间 YYYYMMDDhhmmss。P-256 使用根证书 DER 和 RFC 5915 私钥 DER。证书限制见 [k-crypto-tls](https://github.com/kense-labs/k-crypto-tls/blob/963179603126624a4fcf6459ecc86f2153a62a8c/API.md)。只接受 h2，不降级。ms 范围 1–60000，套接字超时按记录设置，无法保证严格的总耗时。

- secure_status(fd, auth, ms, out) 读取 Status 并核对成员、任期和提交进度。
- secure_read(fd, auth, key, ms, point, value) 查询单键。预先设定 point.cluster，检查任期与修订下界。缺失键的 modified 为零。
- secure_put(fd, auth, key, value, ms, prior) 根据预先可信的 Identity 检查回执。调用方负责确认目标，集群标识只能在收到回复后核对。仅当集群一致、任期未倒退、修订严格增加时更新 prior。即使返回失败写入也可能已生效，应查询再决定是否重试。
- secure_snapshot(fd, auth, ms, limit, out, receipt) 接收到空缓冲区，沿用 snapshot_stream 的容量、摘要和尾部状态检查，不自动落盘。

一次请求最多 16379 字节 protobuf。普通回复最多 65530 字节。快照数据上限 64 MiB。支持单流，未实现 TLS 票据、密钥更新、复用和自动重试。仅供实验。

## 双向 TLS 的事务、Watch 和租约

继续使用 Credentials 和调用方持有的 TCP 句柄。每次一元请求、每个 Watch 和每个续租流分别使用新连接。以下接口不自动重试写入。

- secure_compare(fd, auth, key, expected, value, remove, ms, prior) 以键的修改修订作条件，expected 为 0 表示要求键缺失。仅在集群一致、任期未回退、修订增加且事务结果匹配时更新 Identity。条件不成立返回 7，prior 不变。
- secure_watch(fd, auth, key, from, cluster, ms, stream) 从正修订 from 开始，stream 使用新建或已 reset_stream 的 SecureStream。secure_next(stream, ms, cursor, value) 每次返回创建确认、进度或一条事件。确认和进度不推进游标。事件必须属于目标集群与键，修订不早于 from，严格递增且不超过响应头修订。整批校验后按顺序逐条交付。最多接收 4 MiB 单条 gRPC 消息，不支持碎片标志。单独保存游标与值，断线后从游标加一重新订阅。
- secure_compact(fd, auth, through, ms, prior) 要求 through 在已知修订范围内。Watch 返回 3 且 stream.w.compacted 为正时，可用 secure_refresh(fd, auth, key, cluster, ms, cursor, value) 线性一致读取并按响应头修订更新游标，包含键缺失的情形。
- secure_lease(fd, auth, method, id, ttl, keys, ms, state, rows, raw) 使用与 lease_request 相同的四种方法。预设 state.source.cluster，键列表是 raw 的偏移。secure_put 的可选末参数 lease 指定租约 ID，默认 0。
- secure_keep_open(fd, auth, cluster, ms, stream) 建立长连接。secure_pulse(stream, id, ms, reply) 在同一双向流上依次续租。TTL 为零表示租约已失效。调用方负责续租时机。

同一流仅供单个调用者依次使用。结束或失败后调用 reset_stream(stream) 并关闭原始 fd。重置不会关闭外部句柄。网络失败时写入可能已执行，集群 ID 在响应阶段核对。未提供跨资源原子更新或生产级 TLS 保证。

## 双向 TLS 前缀列表与批量事件

- secure_list(fd, auth, limit, ms, cursor, rows, raw) 以 ListCursor { cluster, prefix, .. } 开始。前缀为 1–4096 字节，limit 为 1–256。每页使用新连接，首个成功响应固定快照修订。后续从上一页末键追加零字节的位置开始。直到 cursor.done 为真，每次成功替换 rows 和 raw，条目的键值偏移引用对应 raw。单页回复上限 65530 字节，较大值需减小 limit。快照压实后丢弃本次列表，重新列举。
- secure_prefix(fd, auth, prefix, from, cluster, ms, stream) 在独占连接上创建前缀 Watch，from 为正数。完整列举后可从 cursor.revision 加一开始。secure_prefix_next(stream, ms, revision, batch) 接受调用方保存的最后修订。创建确认和空进度回复不推进修订。成功时一次交付整批，revision 取末条事件修订，允许同一修订的多个键。调用方处理完整批次后再持久化游标。
- PrefixBatch.rows 中的 Change 用 raw[key..stop] 表示键，raw[start..end] 表示值，present 区分删除和空值。raw 是拼接的 protobuf 消息，fragments 记录消息数。只接受同一集群、成员、任期、头修订的分片，整批最多 4 MiB、1024 片及 16384 条事件。失败不发布半批结果，关闭原 fd，必要时使用新连接重建列表和订阅。
- secure_pair(fd, auth, key, expected, value, other, second, ms, prior) 以前一个键的修改修订为条件，原子写两个不同键。成功时两个写入回执必须与事务修订一致。条件不满足返回 7。失败保持 prior，网络异常需查询写入结果。

单键 secure_watch 的逐条交付语义保持不变。前缀接口只实现单个订阅，不自动重连，不提供本地缓存与游标共同落盘的原子性。

## 本地成员名称

local_member(root, node, disabled, force, out, wait_ms) 接受已存在且受信任的服务器数据目录。禁用时直接成功且不改变输出。普通启动复用 db/etcd/name，无名称文件或显式强制时以节点名加连字符及 UUID v4 的前八个小写十六进制字符生成。节点名限小写 DNS 标签，总长至多 246 字节，以便完整成员名不超过 255 字节。新子目录使用 0700，写入时文件模式为 0600。

成功返回 0，14 表示名称不合法，15 表示文件操作失败，16 表示锁超时，17 表示 UUID 生成失败。失败不改变 out。损坏名称须显式强制才可覆盖。所有写入者需遵循相同锁协议，异常退出可能留下锁。强制仅用于单独初始化或离线重建，不更改正在运行的集群成员或 WAL。短后缀仅有 32 位，不保证全局唯一。
