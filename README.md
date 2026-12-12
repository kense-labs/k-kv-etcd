# k-kv-etcd

K0627 · 一致性键值服务 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

纯 K etcd v3 客户端，调用方持有可信明文连接。每次 unary 使用新连接，支持单键写删、按键的修改修订号条件创建更新删除并在失败时查询同键、按第一个键的修改版本比较后原子写两个键、压实和单页范围查询。每次 Watch 独占一个连接，固定 ID 1，使用单独的空缓冲区，收到非零返回后关闭并丢弃流。单键事件和删除按修改版本推进，过期后由 refresh 按 Range 头修订重建，再从下一修订恢复。游标和值只在整条验证通过后更新。Entry 引用对应 raw 字节区，范围最多 256 项，不接收 more=true。unary 请求至多 16379 字节、响应至多 65530 字节，Watch 单消息至多 4 MiB。未覆盖 TLS、认证、租约、多路复用、分片事件、任意事务、分页和自动重连。写入遇到超时或坏回复时须重新读取确认。

## 使用与验证

在消费项目运行 `k add kense-labs/k-kv-etcd` 和 `k lock`，然后在源码中使用 `import kv_etcd;`。

[实现](kv_etcd.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

保留 210 个 WatchResponse 观察。新增三种先前修订、四种头修订、四种键修订、七类报文的 336 项范围检查，以及两种流状态、三种先前修订和八种消息的 48 项 Watch 检查。TLC 范围从 209、210 增至 593、594。回环另验跨帧和合并消息、半关闭及截断。模型未证明外部 etcd 原子性、持久性、HTTP/2 调度或恢复时序。保留上述 594 项。新增两类写删操作、三个预期键版本、三个客户端修订下界、四个响应修订和十二种报文组合的 864 项检查。边界增加至 1457、1458。检查错误回复保持输出及区分比较失败，未证明服务端并发线性一致性。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
