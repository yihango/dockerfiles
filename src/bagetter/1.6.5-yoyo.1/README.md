# BaGetter 1.6.5-yoyo.1

内部 NuGet 服务的可追溯镜像。运行时上游固定为 `bagetter/bagetter:1.6.5` 的多架构 manifest digest：

```text
sha256:ed12b9450c7fe97df7d18b0ade1e7737abbfc865807e0ff7d5f3535860266241
```

应用源码固定在 BaGetter `v1.6.5` 的提交 `df8bf4116d4d264ff7fa1fe1809992ca2a208f60`。仓库内补丁仅收敛并发写入：同一进程内按 package identity 串行化首次 mirror，并让第二个文件写入者等待首个原子创建者完成后比较内容、返回 `AlreadyExists`。这同时消除 SQLite 唯一键竞态和 `being used by another process`；除此之外不维护 BaGetter 功能 fork。

运行时将 `/data` 持久化，部署配置至少显式提供：

```text
ApiKey=<secret>
Database__Type=Sqlite
Database__ConnectionString=Data Source=/data/db/bagetter.db
Storage__Type=FileSystem
Storage__Path=/data/packages
Search__Type=Database
Mirror__Enabled=true
Mirror__PackageSource=https://api.nuget.org/v3/index.json
```

API Key 通过运行环境或 `/run/secrets/ApiKey` 注入，不写入镜像。正式部署必须引用 `1.6.5-yoyo.1` 或发布后的 digest，不以 `latest` 作为真源。

发布前运行 `Test-BaGetterCompatibility.ps1`；它会使用临时数据卷验证服务索引、现代包镜像、实际 nupkg 下载、并发首次请求和容器重启持久化，不访问生产 BaGet 数据。
