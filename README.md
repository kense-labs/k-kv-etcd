# k-kv-etcd

K0627 · 一致性键值服务 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

消费已由调用方分流的 etcd v3 单键 WatchResponse protobuf，按严格递增的修改版本原子更新值、存在标志和游标。限制 4 MiB，拒绝分片、压缩历史、取消、错键及重复版本。只解析所需字段，不验证全部元数据，不执行网络请求、范围查询、写事务或持久化恢复。

## 使用与验证

在消费项目运行 `k add kense-labs/k-kv-etcd` 和 `k lock`，然后在源码中使用 `import kv_etcd;`。

[实现](kv_etcd.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

旧版本 0–4，新版本 0–5，正常及错误 watch ID、错键、截断、取消、分片和坏尾事件。另测空值、删除、过期事件与批次失败回滚。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
