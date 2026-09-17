# 说明

ASP.NET Core Runtime 的扩展镜像。

## .NET 10 Noble 统一运行时

`aspnet:10.0-noble-1` 基于内部 `aspnet:10.0-noble`，统一预装 Rider 后端共享的运行时依赖：

- `fontconfig`
- `fonts-noto-cjk`
- `libgdiplus`
- `libgssapi-krb5-2`
- `tzdata`

业务镜像不再重复运行 `apt-get`。`10.0-noble-1` 末尾的 `1` 是内部增强修订号，不表示 Microsoft .NET Patch 版本。同一标签重新发布后，消费端必须显式拉取镜像。

本地验证：

```powershell
docker build -t ltm0203/aspnet:10.0-noble-1-local -f src/aspnet/10.0-noble-1/Dockerfile.linux-amd64 src/aspnet/10.0-noble-1
pwsh src/aspnet/10.0-noble-1/Test-Runtime.ps1
```

---

## gdiplus 和 fontconfig

支持 gdiplus 和 fontconfig 的 asp.net core runtime 镜像

### 镜像列表：
- staneee/aspnet:5-focal-gdi-fontconfig
