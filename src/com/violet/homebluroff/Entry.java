package com.violet.homebluroff;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class Entry implements IXposedHookLoadPackage {

    private static final String TAG = "[HBO] ";
    private static final String TARGET = "com.miui.home";

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lp) throws Throwable {
        if (lp == null || !TARGET.equals(lp.packageName)) return;
        XposedBridge.log(TAG + "load in " + TARGET + " first=" + lp.isFirstApplication);
        try {
            run(lp.classLoader);
        } catch (Throwable t) {
            XposedBridge.log(TAG + "fatal " + t);
            XposedBridge.log(t);
        }
    }

    private void run(ClassLoader cl) {
        String apk = resolveApkPath();
        XposedBridge.log(TAG + "apk=" + apk);
        Set<String> names = new LinkedHashSet<String>();
        if (apk != null) names.addAll(scanDex(apk));
        XposedBridge.log(TAG + "candidates=" + names.size());
        int hooked = 0, classes = 0;
        for (String cn : names) {
            Class<?> c;
            try {
                c = Class.forName(cn, false, cl);
            } catch (Throwable t) {
                continue;
            }
            classes++;
            hooked += hookClass(c, cn);
        }
        XposedBridge.log(TAG + "hooked " + hooked + " methods in " + classes + " classes");
        hookFramework();
    }

    private int hookClass(final Class<?> c, String cn) {
        int n = 0;
        Method[] ms;
        try {
            ms = c.getDeclaredMethods();
        } catch (Throwable t) {
            return 0;
        }
        for (final Method m : ms) {
            String name = m.getName();
            String ln = name.toLowerCase();
            Class<?> rt = m.getReturnType();
            Class<?>[] pt = m.getParameterTypes();
            boolean isStatic = Modifier.isStatic(m.getModifiers());
            if (m.isSynthetic() || m.isBridge()) continue;

            try {
                if (ln.contains("fastblur") || ln.contains("setblurradius") || ln.contains("setbluramount")
                        || ln.contains("setblurlevel") || ln.contains("setbluralpha")) {
                    final boolean hasFloat = containsFloat(pt);
                    final boolean hasInt = containsInt(pt);
                    if (!hasFloat && !hasInt) continue;
                    XposedBridge.hookMethod(m, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam p) {
                            Class<?>[] types = m.getParameterTypes();
                            for (int i = 0; i < types.length; i++) {
                                if (types[i] == float.class) p.args[i] = Float.valueOf(0f);
                                else if (types[i] == int.class && i > 0) p.args[i] = Integer.valueOf(0);
                            }
                        }
                    });
                    XposedBridge.log(TAG + "hook radius: " + c.getName() + "#" + name + sig(pt));
                    n++;
                } else if (rt == boolean.class && ln.contains("blur")) {
                    XposedBridge.hookMethod(m, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam p) {
                            p.setResult(Boolean.FALSE);
                        }
                    });
                    XposedBridge.log(TAG + "hook bool: " + c.getName() + "#" + name + sig(pt));
                    n++;
                } else if (rt == int.class && (ln.equals("getblurtype") || ln.equals("getblurlevel")
                        || ln.equals("getblurradius") || ln.equals("getblurstrengh") || ln.equals("getblurstrength"))) {
                    XposedBridge.hookMethod(m, new XC_MethodHook() {
                        @Override
                        protected void beforeHookedMethod(MethodHookParam p) {
                            p.setResult(Integer.valueOf(0));
                        }
                    });
                    XposedBridge.log(TAG + "hook int: " + c.getName() + "#" + name + sig(pt));
                    n++;
                }
            } catch (Throwable t) {
                XposedBridge.log(TAG + "hook fail " + cn + "#" + name + " -> " + t);
            }
        }
        return n;
    }

    private void hookFramework() {
        try {
            Class<?> view = Class.forName("android.view.View");
            Method sre = view.getDeclaredMethod("setRenderEffect", Class.forName("android.graphics.RenderEffect"));
            XposedBridge.hookMethod(sre, new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam p) {
                    p.args[0] = null;
                }
            });
            XposedBridge.log(TAG + "hook framework: View#setRenderEffect -> null");
        } catch (Throwable t) {
            XposedBridge.log(TAG + "framework hook skipped: " + t);
        }
        try {
            Class<?> re = Class.forName("android.graphics.RenderEffect");
            Method cbe = re.getDeclaredMethod("createBlurEffect", float.class, float.class,
                    Class.forName("android.graphics.Shader$TileMode"));
            XposedBridge.hookMethod(cbe, new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam p) {
                    p.setResult(null);
                }
            });
            XposedBridge.log(TAG + "hook framework: RenderEffect#createBlurEffect -> null");
        } catch (Throwable t) {
            XposedBridge.log(TAG + "blurEffect hook skipped: " + t);
        }
    }

    private static boolean containsFloat(Class<?>[] pt) {
        for (Class<?> t : pt) if (t == float.class) return true;
        return false;
    }

    private static boolean containsInt(Class<?>[] pt) {
        for (Class<?> t : pt) if (t == int.class) return true;
        return false;
    }

    private static String sig(Class<?>[] pt) {
        StringBuilder sb = new StringBuilder("(");
        for (int i = 0; i < pt.length; i++) {
            if (i > 0) sb.append(',');
            sb.append(pt[i].getSimpleName());
        }
        return sb.append(')').toString();
    }

    private static String resolveApkPath() {
        String cp = System.getProperty("java.class.path");
        if (cp != null) {
            for (String p : cp.split(":")) {
                if (p.endsWith(".apk") && new File(p).canRead()) return p;
            }
        }
        String[] fallbacks = {
                "/product/priv-app/MiuiHome/MiuiHome.apk",
                "/system/priv-app/MiuiHome/MiuiHome.apk",
                "/system_ext/priv-app/MiuiHome/MiuiHome.apk"
        };
        for (String p : fallbacks) if (new File(p).canRead()) return p;
        return null;
    }

    private static List<String> scanDex(String apkPath) {
        List<String> out = new ArrayList<String>();
        ZipFile zf = null;
        try {
            zf = new ZipFile(apkPath);
            Enumeration<? extends ZipEntry> en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry ze = en.nextElement();
                if (!ze.getName().endsWith(".dex")) continue;
                byte[] b;
                try {
                    b = readAll(zf.getInputStream(ze));
                } catch (Throwable t) {
                    continue;
                }
                scanBytes(b, out);
            }
        } catch (Throwable t) {
            XposedBridge.log(TAG + "zip fail " + t);
        } finally {
            try { if (zf != null) zf.close(); } catch (Throwable ignored) { }
        }
        return out;
    }

    private static void scanBytes(byte[] b, List<String> out) {
        int i = 0, len = b.length;
        StringBuilder sb = new StringBuilder(128);
        while (i < len) {
            if (b[i] != 'L') { i++; continue; }
            int j = i + 1;
            sb.setLength(0);
            boolean ok = true;
            while (j < len) {
                int c = b[j] & 0xff;
                if (c == ';') break;
                if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
                        || c == '/' || c == '_' || c == '$' || c == '-') {
                    sb.append((char) c);
                    j++;
                    if (sb.length() > 180) { ok = false; break; }
                } else {
                    ok = false;
                    break;
                }
            }
            if (ok && j < len && b[j] == ';' && sb.length() > 8) {
                String desc = sb.toString();
                String low = desc.toLowerCase();
                if (desc.startsWith("com/miui/") && (low.contains("blur") || desc.contains("FolderCling"))) {
                    String bin = desc.replace('/', '.');
                    if (!out.contains(bin)) out.add(bin);
                }
                i = j + 1;
                continue;
            }
            i++;
        }
    }

    private static byte[] readAll(InputStream in) throws Exception {
        ByteArrayOutputStream bos = new ByteArrayOutputStream(1 << 20);
        byte[] buf = new byte[65536];
        int r;
        while ((r = in.read(buf)) > 0) bos.write(buf, 0, r);
        in.close();
        return bos.toByteArray();
    }
}
