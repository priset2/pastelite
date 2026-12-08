# 生成 Windows 分发包（在任意平台交叉编译均可，需要 .NET SDK 8）
#   pwsh scripts/publish-win.ps1
#   pwsh scripts/publish-win.ps1 -Version 0.2.0 -SkipSelfContained
param(
    [string]$Version = "0.1.0",
    [string]$Runtime = "win-x64",
    [switch]$SkipSelfContained,
    [switch]$SkipFrameworkDependent
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$app = Join-Path $root "src/PasteLite.App/PasteLite.App.csproj"
$out = Join-Path $root "build"
New-Item -ItemType Directory -Force -Path $out | Out-Null

function Publish-Variant([string]$name, [bool]$selfContained) {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "pastelite-$name"
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    $args = @(
        "publish", $app,
        "-c", "Release",
        "-r", $Runtime,
        "-p:Version=$Version",
        "-p:PublishTrimmed=false",
        "-o", $dir
    )
    if ($selfContained) { $args += "--self-contained", "true" } else { $args += "--self-contained", "false" }
    & dotnet @args
    if ($LASTEXITCODE -ne 0) { throw "publish 失败：$name" }

    $readme = Join-Path $root "scripts/使用说明.txt"
    if (Test-Path $readme) { Copy-Item $readme (Join-Path $dir "使用说明.txt") }

    $suffix = if ($selfContained) { "" } else { "-fx" }
    $zip = Join-Path $out "PasteLite-$Version-$Runtime$suffix.zip"
    if (Test-Path $zip) { Remove-Item $zip -Force }
    Compress-Archive -Path (Join-Path $dir "*") -DestinationPath $zip -CompressionLevel Optimal
    Remove-Item $dir -Recurse -Force
    $size = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Write-Host "打包完成：$zip ($size MB)" -ForegroundColor Green
}

if (-not $SkipSelfContained) { Publish-Variant "self-contained" $true }
if (-not $SkipFrameworkDependent) { Publish-Variant "framework-dependent" $false }
