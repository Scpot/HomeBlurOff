import dalvik.system.DexClassLoader;
import dalvik.system.DexFile;
import java.io.*;
import java.lang.reflect.*;
import java.util.*;
import java.util.zip.*;

public class Inspect {
    public static void main(String[] args) throws Exception {
        String apkPath = args.length > 0 ? args[0] : "/product/priv-app/MiuiHome/MiuiHome.apk";
        File outDir = new File("/data/local/tmp/insp");
        outDir.mkdirs();
        DexClassLoader cl = new DexClassLoader(apkPath, outDir.getAbsolutePath(), null, ClassLoader.getSystemClassLoader());
        List<File> dexes = new ArrayList<File>();
        ZipFile zf = new ZipFile(apkPath);
        Enumeration<? extends ZipEntry> en = zf.entries();
        while (en.hasMoreElements()) {
            ZipEntry ze = en.nextElement();
            String n = ze.getName();
            if (n.endsWith(".dex")) {
                File f = new File(outDir, n.replace('/', '_'));
                InputStream in = zf.getInputStream(ze);
                OutputStream os = new FileOutputStream(f);
                byte[] buf = new byte[65536]; int r;
                while ((r = in.read(buf)) > 0) os.write(buf, 0, r);
                in.close(); os.close();
                dexes.add(f);
            }
        }
        zf.close();
        System.out.println("DEX COUNT " + dexes.size());
        int total = 0;
        for (File d : dexes) {
            DexFile df = new DexFile(d);
            Enumeration<String> e = df.entries();
            while (e.hasMoreElements()) {
                String cn = e.nextElement();
                total++;
                String ln = cn.toLowerCase(Locale.ROOT);
                if (!(ln.contains("blur") || ln.contains("foldercling") || ln.contains("foldericon") || ln.contains("foldercelllayout"))) continue;
                System.out.println("CLASS " + cn);
                try {
                    Class<?> c = Class.forName(cn, false, cl);
                    for (Field f : c.getDeclaredFields())
                        System.out.println("  F " + Modifier.toString(f.getModifiers()) + " " + f.getType().getSimpleName() + " " + f.getName());
                    for (Method m : c.getDeclaredMethods()) {
                        StringBuilder sb = new StringBuilder("  M ");
                        sb.append(Modifier.toString(m.getModifiers())).append(' ');
                        sb.append(m.getReturnType().getSimpleName()).append(' ').append(m.getName()).append('(');
                        Class<?>[] ps = m.getParameterTypes();
                        for (int i = 0; i < ps.length; i++) { if (i > 0) sb.append(", "); sb.append(ps[i].getSimpleName()); }
                        sb.append(')');
                        System.out.println(sb);
                    }
                } catch (Throwable t) { System.out.println("  !! " + t); }
            }
            df.close();
        }
        System.out.println("TOTAL CLASSES " + total);
    }
}
