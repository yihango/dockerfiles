[CmdletBinding()]
param(
    [string]$Image = 'ltm0203/aspnet:10.0-noble-1-local'
)

$ErrorActionPreference = 'Stop'

$probe = @'
set -eu
dotnet --info >/tmp/dotnet-info.txt
dotnet --list-runtimes | grep -F 'Microsoft.AspNetCore.App 10.'
ldconfig -p | grep -F 'libgssapi_krb5.so.2'
ldconfig -p | grep -F 'libgdiplus.so'
fc-list | grep -i -m 1 'Noto.*CJK'
test -e /usr/share/zoneinfo/Asia/Shanghai
printf 'RUNTIME_SMOKE=PASS\n'
'@

& docker run --rm --entrypoint /bin/sh $Image -c $probe | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "增强 ASP.NET Runtime 验证失败，退出码：$LASTEXITCODE"
}
