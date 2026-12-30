#requires -Version 5.1
<#
  iQOO neo3 一键提权 (com.pdroot.app) - reproducible local build (Windows PowerShell)
  No Android SDK / Gradle required: only JDK 17 + Android build-tools + platform android.jar.

  Toolchain layout (default: .\toolchain):
    toolchain\jdk\jdk-17.0.21.1+2
    toolchain\buildtools\android-15          (aapt2.exe, aapt.exe, aidl.exe, d8.bat, zipalign.exe, apksigner.bat)
    toolchain\platform\android-35\android.jar

  Override with:
    $env:IQOO_TOOLCHAIN    = 'D:\android\toolchain'
    $env:IQOO_JDK          = 'D:\jdk17'
    $env:IQOO_BUILDTOOLS   = 'D:\build-tools'
    $env:IQOO_ANDROID_JAR  = 'D:\platform\android-35\android.jar'
    $env:IQOO_ASSETS       = 'D:\full-assets'   (default: .\assets)

  Notes on assets:
    This repo ships the run scripts (*.sh) under .\assets. Binary assets that the
    one-click flow uploads to the phone (ksud, ksu_tpl.ko, ksu_uapi_patched.ko,
    ksushim2_patched.ko, koreloc, su_bin, ghostlock_pd1981, curl_static, ...) are
    third-party / prebuilt binaries and are NOT redistributed here.
    Unpack them from the original APK (assets/ inside the APK) into .\assets, or
    point IQOO_ASSETS at your own copy, before building a flashable APK.

  Signing:
    $env:IQOO_KEYSTORE     = 'C:\path\to\release.jks'
    $env:IQOO_KEYSTORE_PASS = '...'
    $env:IQOO_KEY_ALIAS    = 'iqoo' (optional)
    If IQOO_KEYSTORE is unset, a local debug keystore is generated under .\build\ (gitignored).
#>
$ErrorActionPreference = 'Stop'
$base = $PSScriptRoot
$tc   = if ($env:IQOO_TOOLCHAIN) { $env:IQOO_TOOLCHAIN } else { "$base\toolchain" }
$jdk  = if ($env:IQOO_JDK) { $env:IQOO_JDK } else { "$tc\jdk\jdk-17.0.21.1+2" }
$bt   = if ($env:IQOO_BUILDTOOLS) { $env:IQOO_BUILDTOOLS } else { "$tc\buildtools\android-15" }
$ajar = if ($env:IQOO_ANDROID_JAR) { $env:IQOO_ANDROID_JAR } else { "$tc\platform\android-35\android.jar" }
$app  = "$base\app"
$ast  = if ($env:IQOO_ASSETS) { $env:IQOO_ASSETS } else { "$base\assets" }
$out  = "$base\build"

$env:JAVA_HOME = $jdk
$env:PATH = "$jdk\bin;$bt;$env:PATH"

foreach ($f in @("$jdk\bin\javac.exe", "$bt\aapt2.exe", "$bt\aidl.exe", "$bt\d8.bat", "$bt\zipalign.exe", "$bt\apksigner.bat", $ajar)) {
    if (-not (Test-Path $f)) { throw "Missing toolchain file: $f" }
}
if (-not (Test-Path $ast)) { throw "Assets directory not found: $ast (set IQOO_ASSETS)" }
if (-not (Test-Path "$ast\ksu_boot.sh")) { Write-Host "WARN: $ast\ksu_boot.sh not found - the one-click flow needs it on device" }

New-Item -ItemType Directory -Path "$out\gen", "$out\classes", "$out\dex" -Force | Out-Null
Remove-Item "$out\res.zip", "$out\base.apk", "$out\aligned.apk", "$out\classes.jar", "$out\dex\classes.dex" -Force -ErrorAction SilentlyContinue

Write-Host '[1/9] aapt2 compile'
& "$bt\aapt2.exe" compile --dir "$app\src\main\res" -o "$out\res.zip"
if ($LASTEXITCODE -ne 0) { throw 'aapt2 compile failed' }

Write-Host '[2/9] aapt2 link'
& "$bt\aapt2.exe" link -I $ajar -o "$out\base.apk" `
    --manifest "$app\src\main\AndroidManifest.xml" `
    -A "$ast" `
    "$out\res.zip" --java "$out\gen" `
    --min-sdk-version 24 --target-sdk-version 28
if ($LASTEXITCODE -ne 0) { throw 'aapt2 link failed' }

Write-Host '[3/9] aidl'
$aidls = Get-ChildItem "$app\src\main\aidl" -Recurse -Filter '*.aidl' | ForEach-Object { $_.FullName }
& "$bt\aidl.exe" --lang=java -I "$app\src\main\aidl" -I "$app\framework-aidl" -o "$out\gen" @aidls
if ($LASTEXITCODE -ne 0) { throw 'aidl failed' }

Write-Host '[4/9] javac'
$srcs = @(Get-ChildItem "$out\gen" -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
$srcs += @(Get-ChildItem "$app\src\main\java" -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
$argfile = "$out\srcs.txt"
[System.IO.File]::WriteAllLines($argfile, $srcs, (New-Object System.Text.UTF8Encoding($false)))
& "$jdk\bin\javac.exe" -source 8 -target 8 -encoding UTF-8 -nowarn `
    -cp $ajar -d "$out\classes" "@$argfile"
if ($LASTEXITCODE -ne 0) { throw 'javac failed' }

Write-Host '[5/9] package classes.jar'
& "$jdk\bin\jar.exe" cf "$out\classes.jar" -C "$out\classes" .
if ($LASTEXITCODE -ne 0) { throw 'jar failed' }

Write-Host '[6/9] d8 dex'
& "$bt\d8.bat" --min-api 24 --output "$out\dex" --lib $ajar "$out\classes.jar"
if ($LASTEXITCODE -ne 0) { throw 'd8 failed' }

Write-Host '[7/9] add classes.dex to apk'
Push-Location "$out\dex"
& "$jdk\bin\jar.exe" uf "$out\base.apk" classes.dex
Pop-Location
if ($LASTEXITCODE -ne 0) { throw 'jar uf failed' }

Write-Host '[8/9] zipalign'
& "$bt\zipalign.exe" -p -f 4 "$out\base.apk" "$out\aligned.apk"
if ($LASTEXITCODE -ne 0) { throw 'zipalign failed' }

Write-Host '[9/9] sign'
$alias = if ($env:IQOO_KEY_ALIAS) { $env:IQOO_KEY_ALIAS } else { 'iqoo' }
if ($env:IQOO_KEYSTORE) {
    $ks   = $env:IQOO_KEYSTORE
    $pass = $env:IQOO_KEYSTORE_PASS
    if (-not $pass) { throw 'IQOO_KEYSTORE is set but IQOO_KEYSTORE_PASS is empty' }
} else {
    $ks   = "$out\debug.jks"
    $pass = 'androiddebug'
    if (-not (Test-Path $ks)) {
        & "$jdk\bin\keytool.exe" -genkeypair -keystore $ks -storepass $pass `
            -keypass $pass -alias $alias -keyalg RSA -keysize 2048 -validity 10000 `
            -dname "CN=iQOO neo3 OneClick Debug, OU=Local, O=Personal, L=CN, S=CN, C=CN" | Out-Null
    }
}
$final = "$base\iQOO-neo3-oneclick.apk"
$signArgs = @('sign', '--ks', $ks, '--ks-pass', "pass:$pass", '--key-pass', "pass:$pass")
if ($env:IQOO_KEY_ALIAS) { $signArgs += @('--ks-key-alias', $env:IQOO_KEY_ALIAS) }
$signArgs += @('--out', $final, "$out\aligned.apk")
& "$bt\apksigner.bat" @signArgs
if ($LASTEXITCODE -ne 0) { throw 'apksigner failed' }

& "$bt\apksigner.bat" verify --verbose --print-certs $final | Select-Object -First 8
& "$bt\aapt.exe" dump badging $final | Select-String -Pattern "package:|application-label:|sdkVersion:|targetSdkVersion:"
"BUILD_OK => $final ($((Get-Item $final).Length) bytes)"
