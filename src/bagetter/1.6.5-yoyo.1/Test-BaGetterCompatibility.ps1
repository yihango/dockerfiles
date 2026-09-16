[CmdletBinding()]
param(
    [string]$Image = 'bagetter/bagetter:1.6.5@sha256:ed12b9450c7fe97df7d18b0ade1e7737abbfc865807e0ff7d5f3535860266241',
    [int]$Port = 18089
)

$ErrorActionPreference = 'Stop'
$containerName = "bagetter-compat-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$dataDirectory = Join-Path ([IO.Path]::GetTempPath()) $containerName
$baseUri = "http://127.0.0.1:$Port"
$packageId = 'Microsoft.EntityFrameworkCore.Tools'
$packageVersion = '10.0.10'
$apiKey = "compat-$([guid]::NewGuid().ToString('N'))"

try {
    New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null
    & docker run -d --name $containerName -p "${Port}:8080" -v "${dataDirectory}:/data" `
        -e 'Database__Type=Sqlite' `
        -e 'Database__ConnectionString=Data Source=/data/db/bagetter.db' `
        -e 'Storage__Type=FileSystem' `
        -e 'Storage__Path=/data/packages' `
        -e 'Search__Type=Database' `
        -e "ApiKey=$apiKey" `
        -e 'Mirror__Enabled=true' `
        -e 'Mirror__PackageSource=https://api.nuget.org/v3/index.json' `
        $Image | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'BaGetter 容器启动失败。' }

    $deadline = (Get-Date).AddMinutes(2)
    do {
        try {
            $serviceIndex = Invoke-WebRequest -Uri "$baseUri/v3/index.json" -TimeoutSec 5
            if ($serviceIndex.StatusCode -eq 200) { break }
        } catch {
            Start-Sleep -Seconds 2
        }
    } while ((Get-Date) -lt $deadline)
    if ($null -eq $serviceIndex -or $serviceIndex.StatusCode -ne 200) { throw 'BaGetter 服务索引未就绪。' }

    $pushProject = Join-Path $dataDirectory 'push-source'
    New-Item -ItemType Directory -Path $pushProject -Force | Out-Null
    @'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net9.0</TargetFramework>
    <PackageId>Yoyo.BaGetter.CompatibilityProbe</PackageId>
    <Version>1.0.0</Version>
    <Authors>YoyoSoft</Authors>
    <Description>Ephemeral BaGetter compatibility probe.</Description>
  </PropertyGroup>
</Project>
'@ | Set-Content -LiteralPath (Join-Path $pushProject 'Probe.csproj') -Encoding UTF8
    'namespace Yoyo.BaGetter.CompatibilityProbe; public sealed class Probe { }' | Set-Content -LiteralPath (Join-Path $pushProject 'Probe.cs') -Encoding UTF8
    & dotnet pack (Join-Path $pushProject 'Probe.csproj') -c Release -o (Join-Path $pushProject 'packages') --nologo | Out-Host
    if ($LASTEXITCODE -ne 0) { throw '兼容探针包构建失败。' }
    $probePackage = Get-ChildItem -LiteralPath (Join-Path $pushProject 'packages') -Filter '*.nupkg' | Select-Object -First 1
    $pushConfig = Join-Path $pushProject 'NuGet.Config'
    @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources><clear /><add key="bagetter" value="$baseUri/v3/index.json" allowInsecureConnections="true" /></packageSources>
</configuration>
"@ | Set-Content -LiteralPath $pushConfig -Encoding UTF8
    & dotnet nuget push $probePackage.FullName --source bagetter --api-key $apiKey --configfile $pushConfig | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'BaGetter push 验证失败。' }
    $probeRegistration = Invoke-WebRequest -Uri "$baseUri/v3/registration/yoyo.bagetter.compatibilityprobe/index.json" -TimeoutSec 30
    $probeContent = Invoke-WebRequest -Uri "$baseUri/v3/package/yoyo.bagetter.compatibilityprobe/1.0.0/yoyo.bagetter.compatibilityprobe.1.0.0.nupkg" -TimeoutSec 30
    if ($probeRegistration.StatusCode -ne 200 -or $probeContent.StatusCode -ne 200 -or $probeContent.RawContentLength -le 0) {
        throw '已 push 包的 registration 或 actual nupkg GET 验证失败。'
    }

    $registrationUrl = "$baseUri/v3/registration/$($packageId.ToLowerInvariant())/index.json"
    $registration = Invoke-WebRequest -Uri $registrationUrl -TimeoutSec 120
    if ($registration.StatusCode -ne 200) { throw '现代包 registration 镜像失败。' }

    $packageUrl = "$baseUri/v3/package/$($packageId.ToLowerInvariant())/$packageVersion/$($packageId.ToLowerInvariant()).$packageVersion.nupkg"
    $requests = 1..6 | ForEach-Object {
        Start-Job -ScriptBlock {
            param($Uri)
            $lastError = $null
            foreach ($attempt in 1..12) {
                try {
                    $response = Invoke-WebRequest -Uri $Uri -TimeoutSec 120
                    return [pscustomobject]@{ StatusCode = $response.StatusCode; Length = $response.RawContentLength; Attempts = $attempt; Error = $null }
                } catch {
                    $lastError = $_.Exception.Message
                    Start-Sleep -Seconds 2
                }
            }
            [pscustomobject]@{ StatusCode = 0; Length = 0; Attempts = 12; Error = $lastError }
        } -ArgumentList $packageUrl
    }
    $results = @($requests | Wait-Job | Receive-Job)
    $requests | Remove-Job -Force
    if ($results.Count -ne 6 -or @($results | Where-Object { $_.StatusCode -ne 200 -or $_.Length -le 0 }).Count -gt 0) {
        throw "并发首次镜像未全部成功：$($results | ConvertTo-Json -Compress)"
    }
    $serverLog = (& docker logs $containerName 2>&1 | Out-String)
    $conflictLines = @($serverLog -split "`r?`n" | Where-Object { $_ -match '(?i)UNIQUE constraint failed|being used by another process|Failed to persist content' })
    if ($conflictLines.Count -gt 0) {
        throw "并发首次镜像出现数据库或 package blob 持久化冲突：$($conflictLines -join ' | ')"
    }

    & docker restart $containerName | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'BaGetter 容器重启失败。' }
    Start-Sleep -Seconds 5
    $persisted = Invoke-WebRequest -Uri $packageUrl -TimeoutSec 60
    if ($persisted.StatusCode -ne 200 -or $persisted.RawContentLength -le 0) { throw '容器重启后 package content 不可读。' }

    $restoreProject = Join-Path $dataDirectory 'restore-probe'
    New-Item -ItemType Directory -Path $restoreProject -Force | Out-Null
    @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup>
  <ItemGroup><PackageReference Include="$packageId" Version="$packageVersion" /></ItemGroup>
</Project>
"@ | Set-Content -LiteralPath (Join-Path $restoreProject 'RestoreProbe.csproj') -Encoding UTF8
    @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources><clear /><add key="bagetter" value="$baseUri/v3/index.json" allowInsecureConnections="true" /></packageSources>
</configuration>
"@ | Set-Content -LiteralPath (Join-Path $restoreProject 'NuGet.Config') -Encoding UTF8
    & dotnet restore (Join-Path $restoreProject 'RestoreProbe.csproj') --configfile (Join-Path $restoreProject 'NuGet.Config') --no-cache --nologo | Out-Host
    if ($LASTEXITCODE -ne 0) { throw '.NET 10 forced-internal-feed restore 验证失败。' }

    [pscustomobject]@{
        image = $Image
        serviceIndex = $serviceIndex.StatusCode
        push = 'PASS'
        registration = $probeRegistration.StatusCode
        actualPackageGet = $probeContent.StatusCode
        concurrentRequests = $results.Count
        maxAttempts = ($results | Measure-Object -Property Attempts -Maximum).Maximum
        packageBytes = $persisted.RawContentLength
        restartPersistence = 'PASS'
        dotnet10Restore = 'PASS'
        result = 'PASS'
    } | ConvertTo-Json -Depth 5
}
finally {
    & docker rm -f $containerName 2>$null | Out-Null
    if (Test-Path -LiteralPath $dataDirectory) {
        Remove-Item -LiteralPath $dataDirectory -Recurse -Force
    }
}
