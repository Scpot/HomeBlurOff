#Requires -Version 5.1
<#
  HomeBlurOff 一键构建脚本
  流程：javac → d8 → aapt2 link → 打入 classes.dex → zipalign → apksigner(v1+v2+v3) → verify

  示例：
    .\build.ps1 -KsAlias hbo -KsPass 你的密码
    .\build.ps1 -KsAlias hbo -KsPass 你的密码 -UsePrebuiltManifest
    .\build.ps1 -AndroidJar D:\sdklib\android.jar -R8Jar D:\sdklib\r8.jar -BuildTools "C:\Android\Sdk\build-tools\34.0.0"

  环境变量也可：$env:HBO_KS_ALIAS / $env:HBO_KS_PASS / $env:ANDROID_HOME / $env:ANDROID_SDK_ROOT
#>
[CmdletBinding()]
param(
    [string]$AndroidJar      = '',
    [string]$R8Jar           = '',
    [string]$BuildTools      = '',
    [string]$KsPath          = '',
    [string]$KsAlias         = '',
    [string]$KsPass          = '',
    [string]$OutApk          = '',
    [int]$MinSdk             = 34,
    [int]$JavaSource         = 8,
    [switch]$UsePrebuiltManifest
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location -LiteralPath $root

function Say($m) { Write-Host "[HBO] $m" -ForegroundColor Cyan }
function Fail($m) { throw "[HBO] $m" }

# ---------- 工具发现 ----------
$sdkRoots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk", "C:\Android\Sdk") |
    Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

function Find-BuildTool([string]$name) {
    if ($BuildTools) {
        $p = Join-Path $BuildTools $name
        if (Test-Path $p) { return $p }
        $p = Join-Path $BuildTools "$name.bat"
        if (Test-Path $p) { return $p }
    }
    foreach ($s in $sdkRoots) {
        $bt = Join-Path $s 'build-tools'
        if (-not (Test-Path $bt)) { continue }
        $ver = Get-ChildItem -LiteralPath $bt -Directory -ErrorAction SilentlyContinue | Sort-Object {
                   $n = ($_.Name -replace '[^\d\.].*$','')
                   if ($n -match '^\d+(\.\d+)*$') { [version]$n } else { [version]'0.0' }
               } | Select-Object -Last 1
        if (-not $ver) { continue }
        foreach ($cand in @((Join-Path $ver.FullName $name), (Join-Path $ver.FullName "$name.bat"), (Join-Path $ver.FullName "$name.exe"))) {
            if (Test-Path $cand) { return $cand }
        }
    }
    return $null
}

$java = (Get-Command java -ErrorAction SilentlyContinue)
$javac = (Get-Command javac -ErrorAction SilentlyContinue)

if (-not $AndroidJar) {
    foreach ($cand in @("$root\..\HomeBlurOff-toolchain\android.jar", "$root\android.jar")) {
        if (Test-Path $cand) { $AndroidJar = (Resolve-Path $cand).Path; break }
    }
}
if (-not $AndroidJar) {
    foreach ($s in $sdkRoots) {
        $p = Join-Path $s 'platforms\android-34\android.jar'
        if (Test-Path $p) { $AndroidJar = $p; break }
    }
}
if (-not $R8Jar) {
    foreach ($cand in @("$root\..\HomeBlurOff-toolchain\r8.jar", "$root\r8.jar")) {
        if (Test-Path $cand) { $R8Jar = (Resolve-Path $cand).Path; break }
    }
}
if (-not $KsPath) {
    if (Test-Path "$root\ks.jks") { $KsPath = "$root\ks.jks" }
}
if (-not $KsAlias) { $KsAlias = $env:HBO_KS_ALIAS }
if (-not $KsPass)  { $KsPass  = $env:HBO_KS_PASS }
if (-not $OutApk)  { $OutApk  = "$root\HomeBlurOff.apk" }

Say "root       = $root"
Say "android.jar= $AndroidJar"
Say "r8.jar     = $R8Jar"
Say "keystore   = $KsPath (alias=$KsAlias)"

if (-not $javac) { Fail '找不到 javac，请先安装 JDK 17+ 并加入 PATH' }
if (-not $java)  { Fail '找不到 java' }
if (-not $AndroidJar -or -not (Test-Path $AndroidJar)) { Fail '找不到 android.jar（-AndroidJar 指定，或放到 ..\HomeBlurOff-toolchain\）' }
if (-not $R8Jar -or -not (Test-Path $R8Jar))           { Fail '找不到 r8.jar（-R8Jar 指定，d8 从它里面跑）' }
if (-not $KsPath -or -not (Test-Path $KsPath))         { Fail '找不到签名密钥 ks.jks（-KsPath 指定）' }
if (-not $KsAlias) { Fail '缺签名别名，用 -KsAlias 或 $env:HBO_KS_ALIAS 给出（keytool -list -v -keystore ks.jks 可查）' }
if (-not $KsPass)  { Fail '缺签名密码，用 -KsPass 或 $env:HBO_KS_PASS 给出' }

$apksigner = Find-BuildTool 'apksigner'
$zipalign  = Find-BuildTool 'zipalign'
$aapt2     = Find-BuildTool 'aapt2'
if (-not $UsePrebuiltManifest -and -not $aapt2) {
    Fail '找不到 aapt2（Android SDK build-tools）；没装 SDK 就加 -UsePrebuiltManifest 走预编译清单'
}
Say "aapt2      = $(if($aapt2){$aapt2}else{'<skipped>'} )"
Say "zipalign   = $(if($zipalign){$zipalign}else{'<missing, apksigner 会对 v2+ 自行对齐>'})"
Say "apksigner  = $apksigner"
if (-not $apksigner) { Fail '找不到 apksigner（Android SDK build-tools）' }

# ---------- 清理 ----------
$build = "$root\build"
if (Test-Path $build) { Remove-Item -LiteralPath $build -Recurse -Force }
$dirs = @('stubcls','classes','dex') | ForEach-Object { New-Item -ItemType Directory -Force -Path (Join-Path $build $_) | Out-Null; (Join-Path $build $_) }
$stubOut, $clsOut, $dexOut = $dirs

# ---------- 1. javac ----------
Say '=== 1/6 javac ==='
$javacBase = @('-encoding','UTF-8',"-source","$JavaSource","-target","$JavaSource",'-nowarn',"-bootclasspath","$AndroidJar")
$stubFiles = Get-ChildItem -LiteralPath "$root\stub" -Recurse -Filter *.java | ForEach-Object { $_.FullName }
if ($stubFiles.Count -eq 0) { Fail 'stub\ 下没有 Java 桩文件' }
& javac @javacBase -d $stubOut @stubFiles
if ($LASTEXITCODE -ne 0) { Fail 'javac 编译 Xposed 桩失败' }

& javac @javacBase -classpath $stubOut -d $clsOut "$root\src\com\violet\homebluroff\Entry.java"
if ($LASTEXITCODE -ne 0) { Fail 'javac 编译 Entry.java 失败' }

# ---------- 2. d8 ----------
Say '=== 2/6 d8 ==='
$classFiles = Get-ChildItem -LiteralPath $clsOut -Recurse -Filter *.class | ForEach-Object { $_.FullName }
if ($classFiles.Count -eq 0) { Fail '没有产出 .class' }
& java -cp $R8Jar com.android.tools.r8.D8 --release --min-api $MinSdk --lib $AndroidJar --output $dexOut @classFiles
if ($LASTEXITCODE -ne 0) { Fail 'd8 失败' }
$dexFile = Join-Path $dexOut 'classes.dex'
if (-not (Test-Path $dexFile)) { Fail 'd8 没产出 classes.dex' }
Say "classes.dex = $((Get-Item $dexFile).Length) bytes"

# ---------- 3. 清单与资源 ----------
Say '=== 3/6 manifest ==='
$stageApk = Join-Path $build 'stage.apk'
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $UsePrebuiltManifest) {
    & $aapt2 link -o $stageApk -I $AndroidJar --manifest "$root\apk\AndroidManifest.xml" -A "$root\apk\assets" --min-sdk-version $MinSdk --auto-add-overlay
    if ($LASTEXITCODE -ne 0) { Fail 'aapt2 link 失败' }
} else {
    Say '使用 apk\prebuilt\ 里的二进制清单与 resources.arsc'
    foreach ($f in 'AndroidManifest.xml','resources.arsc') {
        if (-not (Test-Path "$root\apk\prebuilt\$f")) { Fail "缺 apk\prebuilt\$f" }
    }
    $tmp = Join-Path $build 'stage_src'
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    Copy-Item -LiteralPath "$root\apk\prebuilt\AndroidManifest.xml" -Destination $tmp -Force
    Copy-Item -LiteralPath "$root\apk\prebuilt\resources.arsc"       -Destination $tmp -Force
    Copy-Item -LiteralPath "$root\apk\assets" -Destination $tmp -Recurse -Force
    $zip = [System.IO.Compression.ZipFile]::Open($stageApk, 'Create')
    foreach ($f in @('AndroidManifest.xml','resources.arsc','assets/xposed_init')) {
        $src = Join-Path $tmp ($f -replace '/','\')
        if (Test-Path $src) { [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $src, $f, 'Optimal') }
    }
    $zip.Dispose()
}

# ---------- 4. 打入 classes.dex ----------
Say '=== 4/6 打包 dex ==='
$zip = [System.IO.Compression.ZipFile]::Open($stageApk, 'Update')
$existing = $zip.Entries | Where-Object { $_.FullName -eq 'classes.dex' }
foreach ($e in $existing) { $e.Delete() }
[void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $dexFile, 'classes.dex', 'Optimal')
$zip.Dispose()

# ---------- 5. zipalign + 签名 ----------
Say '=== 5/6 zipalign + sign ==='
$aligned = Join-Path $build 'aligned.apk'
if ($zipalign) {
    & $zipalign -p -f 4 $stageApk $aligned
    if ($LASTEXITCODE -ne 0) { Fail 'zipalign 失败' }
} else {
    Copy-Item -LiteralPath $stageApk -Destination $aligned -Force
}

$tmpOut = Join-Path $build 'signed.apk'
& $apksigner sign --ks $KsPath --ks-key-alias $KsAlias --ks-pass "pass:$KsPass" --key-pass "pass:$KsPass" `
                  --v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true `
                  --out $tmpOut $aligned
if ($LASTEXITCODE -ne 0) { Fail 'apksigner sign 失败（别名或密码不对？）' }

# ---------- 6. 校验并输出 ----------
Say '=== 6/6 verify ==='
& $apksigner verify --print-certs -v $tmpOut
if ($LASTEXITCODE -ne 0) { Fail 'apksigner verify 未通过，产物不可用' }

Copy-Item -LiteralPath $tmpOut -Destination $OutApk -Force
$size = (Get-Item $OutApk).Length
Say "输出: $OutApk  ($size bytes / $([math]::Round($size/1KB,1)) KB)"
if ($size -gt 25MB) { Say '警告：超过 25 MB，GitHub 网页上传会失败' }

# 设备在的话顺手装一下
$adb = Get-Command adb -ErrorAction SilentlyContinue
if ($adb) {
    $dev = (& adb devices) -split "`n" | Where-Object { $_ -match "\sdevice$" }
    if ($dev) { Say '检测到设备，执行 adb install -r 验证'; & adb install -r $OutApk }
}
Say 'DONE'
