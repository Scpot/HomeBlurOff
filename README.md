# HomeBlurOff
Disable HyperOS launcher folder background blur.  关闭澎湃OS3 打开桌面文件夹时的模糊 （打开桌面夹和MIUI一样 不模糊 直接是桌面壁纸 但最近任务也会不模糊 直接显示桌面壁纸 但坏处是你无法看到最近任务里的使用内存情况(目前只测试了白壁纸，说不定黑壁纸能看到)）

MIUI / HyperOS 桌面（`com.miui.home`）**打开文件夹背景模糊**关闭模块。Xposed / LSPosed 模块。

打开桌面文件夹时，背景不再做实时高斯模糊 —— 去掉那层实时渲染，滚动更跟手。

- 包名：`com.violet.homebluroff`
- 版本：`1.0` (versionCode 1)
- 最低系统：Android 14（`minSdk 34` / `targetSdk 34`），适配 MIUI 14 / HyperOS 的桌面
- Xposed API：93+（LSPosed 实测可用）
- 作用域：**只**作用于 `com.miui.home`

## 安装

1. 下载本仓库根目录的 `HomeBlurOff.apk`（约 12 KB），安装。
2. 打开 LSPosed → 模块 → 启用 `HomeBlurOff`。
3. 作用域勾选 **系统桌面**（`com.miui.home`）。
4. 重启桌面或重启手机（`adb shell am force-stop com.miui.home` 也能让改动生效）。

卸载模块时先关 LSPosed 里的开关，再正常卸载。

## 看日志

```bash
adb logcat -s LSPosed *:S | findstr HBO
```

正常加载时应有：

```
[HBO] load in com.miui.home first=true
[HBO] apk=/product/priv-app/MiuiHome/MiuiHome.apk
[HBO] candidates=NN
[HBO] hook radius: com.miui.home.launcher.xxx#setBlurRadius(float)
[HBO] hooked N methods in M classes
[HBO] hook framework: View#setRenderEffect -> null
```

`candidates=0` 说明没扫到类（ROM 把桌面装到了非标准路径），`apk=` 那行会显示实际取到的路径。

## 从源码构建

需要：JDK 17+、Android SDK build-tools（`aapt2` / `zipalign` / `apksigner`）、`android.jar`(API 34)、`r8.jar`（d8）。

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1 -KsAlias <别名> -KsPass <密码>
```

直接 `.\build.ps1` 若提示「禁止运行脚本」，用上面带 `-ExecutionPolicy Bypass` 的写法，或先 `Set-ExecutionPolicy -Scope Process Bypass`。

脚本依次：`javac`（target 8）→ `d8`（min-api 34）→ `aapt2 link`（生成 manifest/resources/assets）→ 打包 `classes.dex` → `zipalign -p 4` → `apksigner sign`（v1+v2+v3）→ `apksigner verify`。

工具路径可用参数指定，也会自动在 `ANDROID_HOME` / `ANDROID_SDK_ROOT` / `%LOCALAPPDATA%\Android\Sdk` 里找；`android.jar` 与 `r8.jar` 也可放在仓库外的同级目录 `..\HomeBlurOff-toolchain\`。

没有 `aapt2` 时可用 `-UsePrebuiltManifest`：直接复用 `apk\prebuilt\` 里已编译好的二进制 `AndroidManifest.xml` 与空 `resources.arsc`（只改了 Java 代码、没动 manifest 时足够）。

改版本号改 `apk\AndroidManifest.xml` 里的 `android:versionCode` / `android:versionName`。

> **签名密钥 `ks.jks` 不入库。** 请自行备份；换密钥后 `adb install -r` 会报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，只能先卸载再装。

## 目录

```
HomeBlurOff.apk                 已签名发行版（直接安装）
apk/AndroidManifest.xml         模块清单源文件（可读文本）
apk/assets/xposed_init          入口类声明
apk/prebuilt/                   预编译二进制清单 + 空 resources.arsc（无 aapt2 时用）
src/com/violet/homebluroff/Entry.java   模块主体
stub/de/robv/android/xposed/    编译期用的 Xposed API 桩（不打包）
tools/Inspect.java              上机分析工具：在设备上枚举 MiuiHome 里 blur 相关类与方法
build.ps1                       一键构建脚本
```

## 测试图片

![测试图片](test.jpg)

**测试图片** —— 桌面文件夹截图（Android 1080×2400）
