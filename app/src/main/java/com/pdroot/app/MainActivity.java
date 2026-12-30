package com.pdroot.app;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentValues;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.FileReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.Enumeration;
import java.util.Iterator;
import java.util.Locale;
import java.util.TimeZone;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

import rikka.shizuku.Shizuku;
import rikka.shizuku.ShizukuRemoteProcess;

public class MainActivity extends Activity {

    static final String DIR = "/data/local/tmp";
    static final String APP_VERSION = "3.4";
    static final String LOG_DIR_NAME = "iQOO neo3一键提权";
    static final String LOG_SUBDIR = "Download/" + LOG_DIR_NAME;

    static final String[] ASSETS = {
            "ghostlock_pd1981", "ksu_uapi_patched.ko", "ksushim2_patched.ko", "koreloc",
            "syms_min.txt", "ksua", "ksu_boot.sh", "ksu_tpl.ko", "zygote_restart.sh",
            "tr_test.sh", "grant.sh", "mgr_probe.sh", "su_compat.sh"
    };

    static final String[][] MGRS = {
            new String[]{"com.sukisu.ultra", "SukiSU Ultra"},
            new String[]{"com.sukisu.nova", "SukiSU Nova"},
            new String[]{"me.weishu.kernelsu", "KernelSU"},
            new String[]{"com.rifsxd.ksunext", "KernelSU Next"},
            new String[]{"com.ksu.ultra", "KSU Ultra"},
            new String[]{"com.sukisu.ultra.hidden", "SukiSU（隐藏包名）"}
    };

    // ---------- views ----------
    TextView clockView;
    TextView shizukuView;
    TextView stepTitle;
    TextView stepDetail;
    TextView stepPct;
    TextView logView;
    ProgressBar progressBar;
    ScrollView scroll;
    View statusDot;
    Button bAll, bRoot, bAuth, bStatus, bMgr, bDiag, bSet, bProbe, bGrant, bShare, bClear;

    // ---------- state ----------
    final StringBuilder sb = new StringBuilder();
    final Handler ui = new Handler(Looper.getMainLooper());
    volatile boolean busy = false;
    volatile boolean dead = false;
    String suCli;

    volatile int curPct = 0;
    volatile int creepGen = 0;
    volatile int ksuBase = 76;
    volatile int ksuSpan = 18;
    boolean runEnded = false;
    String runLogName = null;

    final Shizuku.OnBinderReceivedListener binderReceived = new Shizuku.OnBinderReceivedListener() {
        @Override
        public void onBinderReceived() {
            refreshShizuku();
        }
    };

    final Shizuku.OnBinderDeadListener binderDead = new Shizuku.OnBinderDeadListener() {
        @Override
        public void onBinderDead() {
            refreshShizuku();
        }
    };

    final Shizuku.OnRequestPermissionResultListener permListener = new Shizuku.OnRequestPermissionResultListener() {
        @Override
        public void onRequestPermissionResult(int requestCode, int grantResult) {
            log(grantResult == PackageManager.PERMISSION_GRANTED ? "Shizuku 授权成功" : "Shizuku 授权被拒");
            refreshShizuku();
        }
    };

    // ---------- lifecycle ----------

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        clockView = (TextView) findViewById(R.id.clock);
        shizukuView = (TextView) findViewById(R.id.shizukuStatus);
        statusDot = findViewById(R.id.statusDot);
        stepTitle = (TextView) findViewById(R.id.stepTitle);
        stepDetail = (TextView) findViewById(R.id.stepDetail);
        stepPct = (TextView) findViewById(R.id.stepPct);
        progressBar = (ProgressBar) findViewById(R.id.progressBar);
        logView = (TextView) findViewById(R.id.logView);
        scroll = (ScrollView) findViewById(R.id.scroll);

        bAll = (Button) findViewById(R.id.bAll);
        bRoot = (Button) findViewById(R.id.bRoot);
        bAuth = (Button) findViewById(R.id.bAuth);
        bStatus = (Button) findViewById(R.id.bStatus);
        bMgr = (Button) findViewById(R.id.bMgr);
        bDiag = (Button) findViewById(R.id.bDiag);
        bSet = (Button) findViewById(R.id.bSet);
        bProbe = (Button) findViewById(R.id.bProbe);
        bGrant = (Button) findViewById(R.id.bGrant);
        bShare = (Button) findViewById(R.id.bShare);
        bClear = (Button) findViewById(R.id.bClear);

        bAuth.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                log("-- 授权 --");
                requestShizuku();
            }
        });
        bStatus.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            doStatus();
                        }
                    }).start();
                }
            }
        });
        bRoot.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            doRootOnly();
                        }
                    }).start();
                }
            }
        });
        bAll.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            doAll();
                        }
                    }).start();
                }
            }
        });
        bMgr.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            doSwitchMgr();
                        }
                    }).start();
                }
            }
        });
        bDiag.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            doDiag();
                        }
                    }).start();
                }
            }
        });
        bSet.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                doSettings();
            }
        });
        bProbe.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (ensure()) {
                    new Thread(new Runnable() {
                        @Override
                        public void run() {
                            try {
                                if (!uploadAll()) {
                                    return;
                                }
                                log("---- 管理器自检 ----");
                                String out = asRoot("sh /data/local/tmp/mgr_probe.sh 2>&1");
                                for (String line : out.split("\n")) {
                                    log("  " + line);
                                }
                            } catch (Throwable th) {
                                log("FAIL " + th);
                            }
                            ui.post(new Runnable() {
                                @Override
                                public void run() {
                                    shareLog();
                                }
                            });
                        }
                    }).start();
                }
            }
        });
        bGrant.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                showGrantDialog();
            }
        });
        bShare.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                shareLog();
            }
        });
        bClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                synchronized (sb) {
                    sb.setLength(0);
                }
                logView.setText("");
            }
        });

        try {
            Shizuku.addBinderReceivedListenerSticky(binderReceived);
            Shizuku.addBinderDeadListener(binderDead);
            Shizuku.addRequestPermissionResultListener(permListener);
        } catch (Throwable ignored) {
        }

        startClock();
        refreshShizuku();

        log("== iQOO neo3一键提权 v" + APP_VERSION + " ==");
        log("内核：" + kernelVersion());
        log("先点「Shizuku 授权」，再点「一键提权」。");
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshShizuku();
        ui.postDelayed(new Runnable() {
            @Override
            public void run() {
                if (!dead && scroll != null) {
                    scroll.fullScroll(View.FOCUS_DOWN);
                }
            }
        }, 250L);
    }

    @Override
    protected void onDestroy() {
        dead = true;
        creepGen++;
        try {
            Shizuku.removeBinderReceivedListener(binderReceived);
            Shizuku.removeBinderDeadListener(binderDead);
            Shizuku.removeRequestPermissionResultListener(permListener);
        } catch (Throwable ignored) {
        }
        super.onDestroy();
    }

    // ---------- logging ----------

    void log(final String line) {
        synchronized (sb) {
            sb.append(line).append('\n');
        }
        appendRunFile(line);
        ui.post(new Runnable() {
            @Override
            public void run() {
                if (dead) {
                    return;
                }
                String text;
                synchronized (sb) {
                    text = sb.toString();
                }
                logView.setText(text);
                scroll.post(new Runnable() {
                    @Override
                    public void run() {
                        scroll.fullScroll(View.FOCUS_DOWN);
                    }
                });
            }
        });
    }

    File runLogFile() {
        return new File(getFilesDir(), "amm-run.log");
    }

    void appendRunFile(String line) {
        try {
            FileOutputStream fo = new FileOutputStream(runLogFile(), true);
            fo.write((line + "\n").getBytes("UTF-8"));
            fo.close();
        } catch (Throwable ignored) {
        }
    }

    void startRunLog(String tag) {
        SimpleDateFormat f = new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US);
        runLogName = tag + "_" + f.format(new Date()) + ".txt";
        runEnded = false;
        try {
            FileOutputStream fo = new FileOutputStream(runLogFile(), false);
            fo.close();
        } catch (Throwable ignored) {
        }
        SimpleDateFormat d = new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US);
        log("[" + d.format(new Date()) + "] iQOO neo3一键提权 v" + APP_VERSION + " · " + Build.MODEL
                + " · Android " + Build.VERSION.RELEASE + " · " + tag);
    }

    byte[] readFileBytes(File f) {
        try {
            FileInputStream in = new FileInputStream(f);
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) {
                bos.write(buf, 0, n);
            }
            in.close();
            return bos.toByteArray();
        } catch (Throwable th) {
            return null;
        }
    }

    void saveRunLog() {
        if (runLogName == null) {
            return;
        }
        byte[] data = readFileBytes(runLogFile());
        if (data == null || data.length == 0) {
            return;
        }
        if (exportToDownloads(runLogName, data)) {
            log("日志已保存: " + LOG_SUBDIR + "/" + runLogName);
        }
    }

    boolean exportToDownloads(String name, byte[] data) {
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                ContentValues cv = new ContentValues();
                cv.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                cv.put(MediaStore.MediaColumns.MIME_TYPE, "text/plain");
                cv.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/" + LOG_DIR_NAME);
                Uri uri = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv);
                if (uri != null) {
                    OutputStream os = getContentResolver().openOutputStream(uri);
                    if (os != null) {
                        os.write(data);
                        os.flush();
                        os.close();
                        return true;
                    }
                }
            } catch (Throwable th) {
                log("保存到 Download 失败：" + th);
            }
        }
        try {
            File dir = new File(getExternalFilesDir(null), LOG_DIR_NAME);
            if (!dir.exists()) {
                dir.mkdirs();
            }
            File out = new File(dir, name);
            FileOutputStream fos = new FileOutputStream(out);
            fos.write(data);
            fos.flush();
            fos.close();
            log("已保存到 " + out.getAbsolutePath());
            return true;
        } catch (Throwable th) {
            log("保存日志失败：" + th);
            return false;
        }
    }

    void shareLog() {
        String text;
        synchronized (sb) {
            text = sb.toString();
        }
        if (text.trim().length() == 0) {
            log("日志还是空的");
            return;
        }
        String ts = new SimpleDateFormat("MMdd-HHmm", Locale.US).format(new Date());
        String content = ("iQOO neo3一键提权 " + Build.MODEL + " " + Build.VERSION.RELEASE + " " + ts + "\n") + text;
        try {
            File file = new File(getFilesDir(), "amm-log.txt");
            FileOutputStream fos = new FileOutputStream(file);
            fos.write(content.getBytes("UTF-8"));
            fos.flush();
            fos.close();
            log("日志文件: " + file.getAbsolutePath() + " " + file.length() + " B");
        } catch (Throwable th) {
            log("写日志文件失败：" + th);
        }
        Uri streamUri = null;
        try {
            if (exportToDownloads("手动保存_" + ts + ".txt", content.getBytes("UTF-8"))) {
                log("已另存: " + LOG_SUBDIR + "/手动保存_" + ts + ".txt");
            }
        } catch (Throwable th) {
            log("另存失败: " + th);
        }
        boolean providerOk = false;
        try {
            Uri uri = Uri.parse("content://com.pdroot.app.logs/amm-log.txt");
            android.os.ParcelFileDescriptor pfd = getContentResolver().openFileDescriptor(uri, "r");
            if (pfd != null) {
                pfd.close();
                providerOk = true;
                streamUri = uri;
            }
        } catch (Throwable th) {
            log("provider 自检失败: " + th);
        }
        try {
            Intent intent = new Intent(Intent.ACTION_SEND);
            intent.setType("text/plain");
            intent.putExtra(Intent.EXTRA_SUBJECT, "iQOO neo3一键提权 日志 " + ts);
            intent.putExtra(Intent.EXTRA_TEXT, content);
            if (providerOk) {
                intent.putExtra(Intent.EXTRA_STREAM, streamUri);
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                intent.setClipData(ClipData.newRawUri("log", streamUri));
            }
            startActivity(Intent.createChooser(intent, "分享日志"));
        } catch (Throwable th) {
            log("分享失败: " + th);
        }
        try {
            ((ClipboardManager) getSystemService(CLIPBOARD_SERVICE))
                    .setPrimaryClip(ClipData.newPlainText("log", LOG_SUBDIR + "/手动保存_" + ts + ".txt"));
        } catch (Throwable ignored) {
        }
    }

    // ---------- progress ----------

    void applyProgress(final int p, final String title, final String detail) {
        if (progressBar != null) {
            progressBar.setProgress(Math.max(0, Math.min(100, p)));
        }
        if (stepPct != null) {
            stepPct.setText(Math.max(0, Math.min(100, p)) + "%");
        }
        if (title != null && stepTitle != null) {
            stepTitle.setText(title);
        }
        if (detail != null && stepDetail != null) {
            stepDetail.setText(detail);
        }
    }

    /** 进入一个阶段：立即显示标题并开始按预计耗时平滑推进进度（在 [from,to] 区间内）。 */
    void beginStage(final int from, final int to, long expectedMs, final String title, final String detail) {
        final int g = ++creepGen;
        final long t0 = System.currentTimeMillis();
        final long ms = Math.max(250L, expectedMs);
        ui.post(new Runnable() {
            @Override
            public void run() {
                if (g != creepGen) {
                    return;
                }
                curPct = Math.max(curPct, from);
                applyProgress(curPct, title, detail);
            }
        });
        final Runnable tick = new Runnable() {
            @Override
            public void run() {
                if (g != creepGen || dead) {
                    return;
                }
                float f = Math.min(1f, (System.currentTimeMillis() - t0) / (float) ms);
                int p = from + Math.round((to - from) * f);
                if (p > curPct) {
                    curPct = p;
                    applyProgress(curPct, null, null);
                }
                if (f < 1f) {
                    ui.postDelayed(this, 120);
                }
            }
        };
        ui.postDelayed(tick, 150);
    }

    /** 结束当前阶段（停止平滑推进并把进度定到 pct）。 */
    void finishStage(final int pct, final String title, final String detail) {
        creepGen++;
        ui.post(new Runnable() {
            @Override
            public void run() {
                curPct = Math.max(curPct, pct);
                applyProgress(curPct, title, detail);
            }
        });
    }

    void setStageDetail(final String detail) {
        ui.post(new Runnable() {
            @Override
            public void run() {
                stepDetail.setText(detail);
            }
        });
    }

    void onKsuStep(final String label) {
        log("▶ " + label);
        double frac;
        if (label.contains("安装 ksud")) {
            frac = 0.46;
        } else if (label.contains("启动 ksud")) {
            frac = 0.96;
        } else if (label.contains("App Profile")) {
            frac = 0.60;
        } else if (label.contains("su2") || label.contains("WebUI")) {
            frac = 0.74;
        } else if (label.contains("重启管理器")) {
            frac = 0.82;
        } else if (label.contains("自检")) {
            frac = 0.89;
        } else if (label.contains("重定位")) {
            frac = 0.28;
        } else if (label.contains("insmod")) {
            frac = 0.38;
        } else if (label.contains("加载 KernelSU")) {
            frac = 0.16;
        } else if (label.contains("卸载")) {
            frac = 0.12;
        } else if (label.contains("检查")) {
            frac = 0.08;
        } else if (label.contains("准备")) {
            frac = 0.04;
        } else {
            frac = 0.5;
        }
        int base = ksuBase;
        int span = ksuSpan;
        int p = base + (int) Math.round(span * frac);
        beginStage(p, Math.min(base + span - 1, p + 3), 45000L, "⑥ 加载 KSU（ksu_boot.sh）", "当前任务：" + label);
    }

    boolean handleMarker(String line) {
        int i = line.indexOf("##STEP|");
        if (i < 0) {
            return false;
        }
        String label = line.substring(i + 7).trim();
        if (label.length() > 0) {
            onKsuStep(label);
        }
        return true;
    }

    void setBusyUi(final boolean b) {
        ui.post(new Runnable() {
            @Override
            public void run() {
                boolean en = !b;
                bAll.setEnabled(en);
                bRoot.setEnabled(en);
                bAuth.setEnabled(en);
                bStatus.setEnabled(en);
                bMgr.setEnabled(en);
                bDiag.setEnabled(en);
                bProbe.setEnabled(en);
                bGrant.setEnabled(en);
                bAll.setText(b ? "⏳ 提权进行中…" : "⚡ 一键提权（取 root + 加载 KSU）");
            }
        });
    }

    // ---------- shizuku ----------

    void refreshShizuku() {
        new Thread(new Runnable() {
            @Override
            public void run() {
                final String txt;
                final int dot;
                try {
                    if (!Shizuku.pingBinder()) {
                        txt = "Shizuku：未运行（先启动 Shizuku 服务）";
                        dot = R.drawable.dot_offline;
                    } else if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) {
                        txt = "Shizuku：已连接 · 未授权（点「Shizuku 授权」）";
                        dot = R.drawable.dot_warn;
                    } else {
                        txt = "Shizuku：已连接 · 已授权 · v" + Shizuku.getVersion();
                        dot = R.drawable.dot_online;
                    }
                } catch (Throwable th) {
                    return;
                }
                ui.post(new Runnable() {
                    @Override
                    public void run() {
                        if (shizukuView != null) {
                            shizukuView.setText(txt);
                        }
                        if (statusDot != null) {
                            statusDot.setBackgroundResource(dot);
                        }
                    }
                });
            }
        }).start();
    }

    void requestShizuku() {
        new Thread(new Runnable() {
            @Override
            public void run() {
                try {
                    if (!Shizuku.pingBinder()) {
                        log("Shizuku 没在运行：装 Shizuku 并用无线调试启动它");
                        refreshShizuku();
                        return;
                    }
                    log("Shizuku 已连接 v" + Shizuku.getVersion() + " uid=" + Shizuku.getUid() + " " + Shizuku.getSELinuxContext());
                    if (Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED) {
                        log("已有权限，可以直接点「一键」");
                        refreshShizuku();
                    } else {
                        ui.post(new Runnable() {
                            @Override
                            public void run() {
                                Shizuku.requestPermission(2001);
                                log("已弹出授权请求，去通知栏点允许");
                            }
                        });
                    }
                } catch (Throwable th) {
                    log("Shizuku 调用异常：" + th);
                }
            }
        }).start();
    }

    boolean ensure() {
        try {
            if (!Shizuku.pingBinder()) {
                log("Shizuku 未运行：先启动 Shizuku 服务，再点「Shizuku 授权」");
                refreshShizuku();
                return false;
            }
            if (Shizuku.checkSelfPermission() != PackageManager.PERMISSION_GRANTED) {
                log("Shizuku 未授权，先点「Shizuku 授权」");
                refreshShizuku();
                return false;
            }
            return true;
        } catch (Throwable th) {
            log("Shizuku 异常：" + th);
            return false;
        }
    }

    // ---------- shell helpers ----------

    int shRun(String cmd, byte[] stdin) {
        try {
            final ShizukuRemoteProcess proc = Shizuku.newProcess(new String[]{"/system/bin/sh", "-c", cmd}, null, "/");
            if (stdin != null) {
                OutputStream os = proc.getOutputStream();
                os.write(stdin);
                os.flush();
                os.close();
            }
            Thread errThread = new Thread(new Runnable() {
                @Override
                public void run() {
                    try {
                        BufferedReader er = new BufferedReader(new InputStreamReader(proc.getErrorStream()));
                        String line;
                        while ((line = er.readLine()) != null) {
                            if (!handleMarker(line)) {
                                log("  ! " + line);
                            }
                        }
                    } catch (Exception ignored) {
                    }
                }
            });
            errThread.start();
            BufferedReader br = new BufferedReader(new InputStreamReader(proc.getInputStream()));
            String line;
            while ((line = br.readLine()) != null) {
                if (handleMarker(line)) {
                    continue;
                }
                log(line);
            }
            int rc = proc.waitFor();
            errThread.join(2000L);
            return rc;
        } catch (Throwable th) {
            log("执行异常：" + th);
            return -1;
        }
    }

    String sys(String cmd) {
        StringBuilder out = new StringBuilder();
        try {
            ShizukuRemoteProcess proc = Shizuku.newProcess(new String[]{"/system/bin/sh", "-c", cmd}, null, "/");
            BufferedReader br = new BufferedReader(new InputStreamReader(proc.getInputStream()));
            String line;
            while ((line = br.readLine()) != null) {
                out.append(line).append('\n');
            }
            proc.waitFor();
            return out.toString().trim();
        } catch (Throwable th) {
            return "ERR:" + th;
        }
    }

    byte[] assetBytes(String name) throws Exception {
        InputStream in = getAssets().open(name);
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[65536];
        while (true) {
            int n = in.read(buf);
            if (n <= 0) {
                in.close();
                return bos.toByteArray();
            }
            bos.write(buf, 0, n);
        }
    }

    boolean uploadAll() {
        log("---- 上传资产 -> /data/local/tmp ----");
        sys("mkdir -p /data/local/tmp");
        final int total = ASSETS.length;
        for (int idx = 0; idx < total; idx++) {
            final String name = ASSETS[idx];
            setStageDetail("(" + (idx + 1) + "/" + total + ") 正在上传 " + name);
            try {
                byte[] data = assetBytes(name);
                String remote = sys("stat -c %s /data/local/tmp/" + name + " 2>/dev/null");
                if (remote.equals(String.valueOf(data.length))) {
                    log("  skip " + name + "（已是最新）");
                } else {
                    sys("rm -f /data/local/tmp/" + name);
                    int rc = shRun("cat > /data/local/tmp/" + name, data);
                    if (rc != 0 && suClient() != null) {
                        asRoot("rm -f /data/local/tmp/" + name);
                        rc = shRun("cat > /data/local/tmp/" + name, data);
                    }
                    if (rc != 0) {
                        log("!! 上传失败 " + name);
                        return false;
                    }
                    sys("chmod 755 /data/local/tmp/" + name);
                    String check = sys("stat -c %s /data/local/tmp/" + name);
                    log("  OK " + name + " " + data.length + " B" + (check.equals(String.valueOf(data.length)) ? "" : " (校验不符:" + check + ")"));
                }
            } catch (Throwable th) {
                log("!! " + name + " : " + th);
                return false;
            }
        }
        return true;
    }

    String suClient() {
        String cached = suCli;
        if (cached != null) {
            return cached;
        }
        String[] clients = {"/data/local/tmp/su2", "/data/local/tmp/su_mnt/su"};
        for (String c : clients) {
            String last = "";
            for (String line : sys("cd /data/local/tmp && " + c + " -c 'id -u' 2>/dev/null").split("\n")) {
                if (!line.trim().isEmpty()) {
                    last = line.trim();
                }
            }
            if (last.equals("0")) {
                suCli = c;
                return c;
            }
        }
        return null;
    }

    String asRoot(String cmd) {
        String su = suClient();
        if (su == null) {
            return "";
        }
        return sys("cd /data/local/tmp && " + su + " -c '" + cmd.replace("'", "'\\''") + "' 2>&1");
    }

    String kernelVersion() {
        try {
            BufferedReader br = new BufferedReader(new FileReader("/proc/version"));
            String line = br.readLine();
            br.close();
            return line == null ? "?" : line;
        } catch (Throwable th) {
            return "?";
        }
    }

    void sleep(int ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException ignored) {
        }
    }

    // ---------- exploit / ksu ----------

    void startClock() {
        final SimpleDateFormat fmt = new SimpleDateFormat("HH:mm:ss", Locale.CHINA);
        fmt.setTimeZone(TimeZone.getTimeZone("Asia/Shanghai"));
        ui.post(new Runnable() {
            @Override
            public void run() {
                if (dead) {
                    return;
                }
                if (clockView != null) {
                    clockView.setText(fmt.format(new Date()));
                }
                ui.postDelayed(this, 1000L);
            }
        });
    }

    boolean waitStable() {
        long start = System.currentTimeMillis();
        log("---- 等系统稳定（uptime>=90s 且 load1 达标）----");
        long lastReport = 0;
        while (System.currentTimeMillis() - start < 600000) {
            long elapsed = System.currentTimeMillis() - start;
            double limit = (elapsed >= 240000 && elapsed < 420000) ? 6.8d : 992.0d;
            String up = sys("cat /proc/uptime");
            String load = sys("cat /proc/loadavg");
            try {
                double uptime = Double.parseDouble(up.split("\\s+")[0]);
                double load1 = Double.parseDouble(load.split("\\s+")[0]);
                if (uptime >= 90.0d && load1 < limit) {
                    log("  就绪 uptime=" + ((int) uptime) + "s load1=" + load1);
                    return true;
                }
                if (System.currentTimeMillis() - lastReport > 15000) {
                    log("  uptime=" + ((int) uptime) + "s load1=" + load1 + " (阈值 " + limit + ")");
                    lastReport = System.currentTimeMillis();
                }
            } catch (Throwable th) {
                log("  状态读取失败：" + th);
            }
            sleep(3000);
        }
        log("!! 等了 10 分钟仍不稳定，放弃");
        return false;
    }

    String detectMgrPkg() {
        String list = sys("pm list packages | grep -E 'sukisu|kernelsu'");
        String[] cand = {"com.sukisu.ultra", "com.sukisu.nova", "me.weishu.kernelsu", "com.rifsxd.ksunext", "com.ksu.ultra"};
        for (String c : cand) {
            if (list.contains(c)) {
                return c;
            }
        }
        return "com.sukisu.ultra";
    }

    String mgrUid() {
        for (String line : sys("pm list packages -U | grep 'com.sukisu'").split("\n")) {
            int i = line.indexOf("uid:");
            if (i >= 0) {
                return line.substring(i + 4).trim();
            }
        }
        return "";
    }

    boolean runExploit(boolean withKsu) {
        log("---- 运行 exploit " + (withKsu ? "（集成模式：root + 关 sig_enforce + 加载 KSU）" : "（只取 root）") + " ----");
        sys("rm -f /data/local/tmp/root1.log /data/local/tmp/Kaslr.txt");
        String env;
        if (withKsu) {
            String mu = mgrUid();
            log("manager uid = " + (mu.isEmpty() ? "(未取到)" : mu));
            env = "GHOSTLOCK_ROOT5=1 GHOSTLOCK_KSU=1 " + (mu.isEmpty() ? "" : "GHOSTLOCK_KSU_MUID=" + mu + " ") + "GHOSTLOCK_KSU_DIR=" + DIR + " ";
        } else {
            env = "GHOSTLOCK_ROOT5=1 ";
        }
        log("exploit 退出码 " + shRun("cd /data/local/tmp && " + env + "timeout 200 ./ghostlock_pd1981 > root1.log 2>&1; echo __RC__$?", null));
        String tail = sys("tail -n 60 /data/local/tmp/root1.log");
        if (tail.isEmpty()) {
            log("!! 读不到 root1.log：内核可能崩了，设备在重启");
            return false;
        }
        log("---- 日志尾部 ----");
        for (String line : tail.split("\n")) {
            log("  " + line);
        }
        log("sig_enforce 现在: " + sys("cat /sys/module/module/parameters/sig_enforce 2>&1").trim());
        log("Kaslr.txt: " + sys("cat /data/local/tmp/Kaslr.txt 2>&1").trim());
        if (tail.contains("ROOT5_OK")) {
            log("OK exploit 成功");
            return true;
        }
        if (tail.contains("aborting")) {
            log("FAIL 优雅失败：重启手机，等系统稳定后再试");
            return false;
        }
        log("FAIL 没看到 verdict：内核可能崩了。等手机起来、重启 Shizuku 后再试");
        return false;
    }

    boolean verifyRoot() {
        log("---- 验证临时 root ----");
        String su = suClient();
        log("  客户端探测: " + su);
        if (su != null) {
            log("OK 临时 root 可用：客户端 " + su + " -> uid " + asRoot("id -u").trim());
            String base = sys("cat /data/local/tmp/Kaslr.txt 2>&1").trim();
            if (base.isEmpty()) {
                base = "(没有 Kaslr.txt)";
            }
            log("KASLR base = " + base);
            return true;
        }
        log("  ls su2: " + sys("ls -l /data/local/tmp/su2 2>&1"));
        log("  ls su_mnt: " + sys("ls -l /data/local/tmp/su_mnt/su 2>&1"));
        log("  直接跑 su2: " + sys("/data/local/tmp/su2 -c 'id -u' 2>&1"));
        log("  直接跑 su_mnt/su: " + sys("/data/local/tmp/su_mnt/su -c 'id -u' 2>&1"));
        log("FAIL 临时 root 不可用（exploit 日志说成功的话，看 root1.log 里的客户端路径）");
        return false;
    }

    byte[] readAllBytes(InputStream in) throws Exception {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[65536];
        while (true) {
            int n = in.read(buf);
            if (n <= 0) {
                return bos.toByteArray();
            }
            bos.write(buf, 0, n);
        }
    }

    int findBytes(byte[] hay, byte[] needle) {
        outer:
        for (int i = 0; i + needle.length <= hay.length; i++) {
            for (int j = 0; j < needle.length; j++) {
                if (hay[i + j] != needle[j]) {
                    continue outer;
                }
            }
            return i;
        }
        return -1;
    }

    void syncManagerKsud(String mgrPkg) {
        try {
            byte[] best = null;
            try {
                ZipFile zip = new ZipFile(getPackageManager().getApplicationInfo(mgrPkg, 0).sourceDir);
                Enumeration<? extends ZipEntry> en = zip.entries();
                while (en.hasMoreElements()) {
                    ZipEntry e = en.nextElement();
                    String name = e.getName();
                    if (name.startsWith("lib/arm64-v8a/") && name.endsWith(".so") && e.getSize() >= 2000000) {
                        byte[] all = readAllBytes(zip.getInputStream(e));
                        if (all.length >= 4 && (all[0] & 255) == 127 && all[1] == 69 && all[2] == 76 && all[3] == 70
                                && findBytes(all, "/data/adb/ksud".getBytes()) >= 0) {
                            if (best == null || all.length > best.length) {
                                best = all;
                            }
                        }
                    }
                }
                zip.close();
            } catch (Throwable th) {
                log("扫描管理器 APK 失败: " + th);
            }
            if (best == null) {
                log("管理器 APK 里没有内置 ksud，继续用包里自带的");
                return;
            }
            try {
                sys("rm -f /data/local/tmp/ksud");
                int rc = shRun("cat > /data/local/tmp/ksud", best);
                if (rc != 0 && suClient() != null) {
                    asRoot("rm -f /data/local/tmp/ksud");
                    rc = shRun("cat > /data/local/tmp/ksud", best);
                }
                if (rc != 0) {
                    log("写 ksud 失败: rc=" + rc);
                } else {
                    log("已从管理器 APK 取出内置 ksud: " + best.length + " 字节");
                    log("chmod ksud: " + asRoot("chmod 0755 /data/local/tmp/ksud; echo rc=$?").trim());
                }
            } catch (Throwable th) {
                log("写 ksud 失败: " + th);
            }
        } catch (Throwable th) {
            log("取管理器 APK 路径失败: " + th);
        }
    }

    boolean loadKsu() {
        String list = sys("pm list packages | grep -E 'sukisu|kernelsu'");
        log("管理器候选： " + list.replace("\n", " "));
        String[] cand = {"com.sukisu.ultra", "com.sukisu.nova", "me.weishu.kernelsu", "com.rifsxd.ksunext", "com.ksu.ultra"};
        String mgr = null;
        for (String c : cand) {
            if (list.contains(c)) {
                mgr = c;
                break;
            }
        }
        if (mgr == null) {
            mgr = guessMgr();
        }
        if (mgr == null) {
            log("FAIL 没装 SukiSU 管理器：先安装管理器，再点这个按钮");
            return false;
        }
        log("识别到的管理器名: " + labelOf(mgr));
        String su = suClient();
        if (su == null) {
            log("FAIL 没有临时 root，不能加载 KSU");
            return false;
        }
        log("预处理（关 SELinux/sig_enforce）: " + asRoot("echo 0 > /sys/fs/selinux/enforce 2>/dev/null; echo 0 > /sys/module/module/parameters/sig_enforce 2>/dev/null; echo enforce=$(getenforce); echo sig=$(cat /sys/module/module/parameters/sig_enforce 2>/dev/null)").replace("\n", " | "));
        syncManagerKsud(mgr);
        log("---- 加载 KSU（" + mgr + "）----");
        int rc = shRun("cd /data/local/tmp && " + su + " -c 'KSU_MANAGER_PKG=" + mgr + " KSU_DIR=" + DIR + " sh ksu_boot.sh'", null);
        log("ksu_boot 退出码 " + rc);
        String tail = sys("tail -n 25 /data/local/tmp/ksu_boot.log 2>/dev/null");
        for (String line : tail.split("\n")) {
            log("  " + line);
        }
        doStatus();
        return rc == 0 || tail.contains("bring-up complete");
    }

    void doStatus() {
        log("---- 状态 ----");
        log("shell: " + sys("id").replace("\n", " "));
        String mods = sys("grep -E '^kernelsu|^ksushim' /proc/modules");
        log("模块: " + (mods.isEmpty() ? "未加载" : mods.replace("\n", " | ")));
        String su = suClient();
        log("su 客户端: " + (su == null ? "不可用" : su + " -> uid " + asRoot("id -u").trim()));
        log("selinux: " + sys("getenforce"));
        log("Kaslr: " + sys("cat /data/local/tmp/Kaslr.txt 2>&1").trim());
        log("manager_uid: " + asRoot("cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null").trim());
        log("uptime/load: " + sys("cat /proc/uptime /proc/loadavg").replace("\n", " | "));
    }

    // ---------- actions ----------

    void doRootOnly() {
        if (busy) {
            return;
        }
        busy = true;
        setBusyUi(true);
        startRunLog("只取root");
        boolean ok = false;
        try {
            log("==== 只取 root（不加载 KSU）====");
            beginStage(2, 22, 12000, "① 上传工具资产", "正在推送运行脚本与内核模块…");
            if (!uploadAll()) {
                finishStage(100, "上传失败", "请检查 Shizuku 授权与剩余存储空间");
                runEnded = true;
                return;
            }
            beginStage(22, 28, 1500, "② 检查临时 root", "探测 su2 通道…");
            if (suClient() != null) {
                log("已经有临时 root，跳过 exploit");
                finishStage(28, "检测到已有临时 root", "跳过 exploit，直接验证");
            } else {
                finishStage(28, "未检测到临时 root", "继续：等待系统稳定 → 运行 GhostLock exploit");
                beginStage(28, 44, 45000, "③ 等待系统稳定", "等待 uptime ≥ 90s 且负载回落…");
                if (!waitStable()) {
                    finishStage(100, "等待超时", "系统 10 分钟仍未稳定，建议重启后再试");
                    runEnded = true;
                    return;
                }
                beginStage(44, 80, 110000, "④ 运行 GhostLock exploit", "内核漏洞利用中，最长约 200 秒，请勿操作手机…");
                if (!runExploit(false)) {
                    finishStage(100, "exploit 失败", "查看日志；必要时重启手机、重新拉起 Shizuku 后再试");
                    runEnded = true;
                    return;
                }
                finishStage(80, "exploit 成功", "已拿到临时 root（ROOT5_OK）");
            }
            beginStage(80, 98, 4000, "⑤ 验证临时 root", "确认 su2 能返回 uid=0 …");
            if (!verifyRoot()) {
                finishStage(100, "临时 root 不可用", "见日志中的 su2 探测结果");
                runEnded = true;
                return;
            }
            finishStage(100, "完成", "临时 root 已就绪（未加载 KSU）");
            ok = true;
            runEnded = true;
        } finally {
            busy = false;
            setBusyUi(false);
            if (!runEnded) {
                finishStage(curPct, "已停止", "任务意外中止，查看日志");
                runEnded = true;
            }
            log(ok ? "==== 只取 root 流程结束：成功 ====" : "==== 只取 root 流程结束 ====");
            saveRunLog();
            refreshShizuku();
        }
    }

    void doAll() {
        if (busy) {
            return;
        }
        busy = true;
        setBusyUi(true);
        startRunLog("一键提权");
        boolean ok = false;
        try {
            log("==== 一键提权（取 root + 加载 KSU）====");
            beginStage(2, 20, 12000, "① 上传工具资产", "正在推送运行脚本与内核模块…");
            if (!uploadAll()) {
                finishStage(100, "上传失败", "请检查 Shizuku 授权与剩余存储空间");
                runEnded = true;
                return;
            }
            beginStage(20, 26, 1500, "② 检查临时 root", "探测 su2 通道…");
            if (suClient() != null) {
                log("已经有临时 root，跳过 exploit");
                finishStage(26, "检测到已有临时 root", "跳过 exploit，直接验证");
            } else {
                finishStage(26, "未检测到临时 root", "继续：等待系统稳定 → 运行 GhostLock exploit");
                beginStage(26, 38, 45000, "③ 等待系统稳定", "等待 uptime ≥ 90s 且负载回落…");
                if (!waitStable()) {
                    finishStage(100, "等待超时", "系统 10 分钟仍未稳定，建议重启后再试");
                    runEnded = true;
                    return;
                }
                beginStage(38, 68, 110000, "④ 运行 GhostLock exploit", "内核漏洞利用中，最长约 200 秒，请勿操作手机…");
                if (!runExploit(true)) {
                    finishStage(100, "exploit 失败", "查看日志；必要时重启手机、重新拉起 Shizuku 后再试");
                    runEnded = true;
                    return;
                }
                finishStage(68, "exploit 成功", "已拿到临时 root（ROOT5_OK）");
            }
            beginStage(68, 76, 3000, "⑤ 验证临时 root", "确认 su2 能返回 uid=0 …");
            if (!verifyRoot()) {
                finishStage(100, "临时 root 不可用", "见日志中的 su2 探测结果");
                runEnded = true;
                return;
            }
            finishStage(76, "临时 root 已就绪", "开始加载 KernelSU");
            ksuBase = 76;
            ksuSpan = 18;
            beginStage(76, 94, 90000, "⑥ 加载 KSU（ksu_boot.sh）", "加载内核模块、写入 App Profile、修复 su2、启动 ksud…");
            if (!loadKsu()) {
                finishStage(100, "KSU 加载未完成", "查看日志与 ksu_boot.log 尾部");
                runEnded = true;
                return;
            }
            finishStage(94, "KSU 已加载", "内核模块 / App Profile / su2 包装 / ksud 已就绪");
            beginStage(94, 100, 2000, "⑦ 收尾", "保存运行日志…");
            finishStage(100, "全部完成", "可以打开 SukiSU 模块 WebUI 了");
            ok = true;
            runEnded = true;
        } finally {
            busy = false;
            setBusyUi(false);
            if (!runEnded) {
                finishStage(curPct, "已停止", "任务意外中止，查看日志");
                runEnded = true;
            }
            log(ok ? "==== 一键提权流程结束：成功 ====" : "==== 一键提权流程结束 ====");
            saveRunLog();
            refreshShizuku();
        }
    }

    void showGrantDialog() {
        final EditText editText = new EditText(this);
        editText.setHint("com.vt.launcher");
        editText.setText(getSharedPreferences("amm", 0).getString("last_pkg", "com.vt.launcher"));
        new AlertDialog.Builder(this)
                .setTitle("授权（绕开管理器 App Profile）")
                .setMessage("输入包名：授权会直接写进内核 profile，清记录会删掉过期的临时授权（那是“更新 App Profile 失败”的常见原因）。")
                .setView(editText)
                .setNeutralButton("清记录", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        doGrant(editText.getText().toString().trim(), 0);
                    }
                })
                .setNegativeButton("取消", (DialogInterface.OnClickListener) null)
                .setPositiveButton("授权", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        doGrant(editText.getText().toString().trim(), 1);
                    }
                }).show();
    }

    void doGrant(String pkg, final int mode) {
        String text = pkg == null ? "" : pkg.trim();
        int cut = text.indexOf(10);
        if (cut > 0) {
            text = text.substring(0, cut).trim();
        }
        final String clean = text.replaceAll("\\s+", "");
        if (!clean.matches("[A-Za-z0-9._]+")) {
            log("FAIL 包名不合法: [" + clean + "]（弹窗里输入包名，如 bin.mt.plus）");
            Toast.makeText(this, "先输入包名", Toast.LENGTH_SHORT).show();
            return;
        }
        getSharedPreferences("amm", 0).edit().putString("last_pkg", clean).apply();
        new Thread(new Runnable() {
            @Override
            public void run() {
                try {
                    log("---- " + (mode == 1 ? "授权 " : "清记录 ") + clean + " ----");
                    if (suClient() == null) {
                        log("FAIL 没有临时 root：先点「一键提权」，等 KSU 起来再试");
                        return;
                    }
                    if (uploadAll()) {
                        String out = asRoot("sh /data/local/tmp/grant.sh " + clean + " " + (mode == 1 ? "grant" : "clear") + " 2>&1");
                        for (String line : out.split("\n")) {
                            if (!line.trim().isEmpty()) {
                                log("  " + line.trim());
                            }
                        }
                    }
                } catch (Throwable th) {
                    log("FAIL " + th);
                }
            }
        }).start();
    }

    void doSettings() {
        new AlertDialog.Builder(this)
                .setTitle("设置 / 关于")
                .setMessage("iQOO neo3一键提权 v" + APP_VERSION + "（界面重制）\n\n"
                        + "作者：酷安图乐\n应用创作者：酷安爱你梦梦\n\n"
                        + "机型：iQOO Neo3（PD1981）\n"
                        + "原理：GhostLock root5 → SukiSU LKM 临时 root\n\n"
                        + "临时 root 重启失效；一次开机只跑一次 exploit。\n"
                        + "日志目录：" + LOG_SUBDIR + "/")
                .setPositiveButton("好", (DialogInterface.OnClickListener) null)
                .show();
    }

    boolean installed(String pkg) {
        try {
            getPackageManager().getPackageInfo(pkg, 0);
            return true;
        } catch (Throwable th) {
            return false;
        }
    }

    String guessMgr() {
        int bestScore = 0;
        String best = null;
        try {
            Iterator<PackageInfo> it = getPackageManager().getInstalledPackages(0).iterator();
            while (it.hasNext()) {
                String pkg = it.next().packageName;
                if (pkg == null || pkg.equals("com.pdroot.app")) {
                    continue;
                }
                String lower = pkg.toLowerCase();
                String label = labelOf(pkg).toLowerCase();
                int score;
                if (lower.contains("kernelsu")) {
                    score = 5;
                } else if (lower.contains("sukisu")) {
                    score = 4;
                } else if (lower.contains("ksu") || lower.contains("7k")) {
                    score = 3;
                } else {
                    score = (lower.contains("mask") || lower.contains("magisk")) ? 2 : 0;
                }
                if (label.contains("kernelsu") || label.contains("sukisu")) {
                    score = Math.max(score, 5);
                } else if (label.contains("面具") || label.contains("7k")) {
                    score = Math.max(score, 3);
                }
                if (score > bestScore) {
                    best = pkg;
                    bestScore = score;
                }
            }
        } catch (Throwable ignored) {
        }
        return best;
    }

    String labelOf(String pkg) {
        try {
            PackageManager pm = getPackageManager();
            return String.valueOf(pm.getApplicationLabel(pm.getPackageInfo(pkg, 0).applicationInfo));
        } catch (Throwable th) {
            return pkg;
        }
    }

    void doSwitchMgr() {
        log("---- 换管理器（面具）----");
        sys("grep -c '^kernelsu ' /proc/modules 2>/dev/null");
        String cur = sys("cd /data/local/tmp && ./su2 -c 'cat /sys/module/kernelsu/parameters/manager_uid' 2>/dev/null");
        if (cur.isEmpty()) {
            log("当前 manager_uid：读不到（KSU 还没加载？）");
        } else {
            log("当前 manager_uid = " + cur);
        }
        final ArrayList<String> pkgs = new ArrayList<String>();
        final ArrayList<String> labels = new ArrayList<String>();
        for (String[] m : MGRS) {
            if (installed(m[0])) {
                pkgs.add(m[0]);
                labels.add(m[1] + "  (" + m[0] + ")");
            }
        }
        try {
            Iterator<PackageInfo> it = getPackageManager().getInstalledPackages(0).iterator();
            while (it.hasNext()) {
                String pkg = it.next().packageName;
                if (pkg == null || pkg.isEmpty() || pkgs.contains(pkg)) {
                    continue;
                }
                String label = labelOf(pkg);
                String lower = pkg.toLowerCase();
                String lowerLabel = label.toLowerCase();
                String[] keysPkg = {"kernelsu", "sukisu", "ksu", "magisk", "mask", "7k"};
                String[] keysLabel = {"面具", "kernelsu", "sukisu", "ksu", "magisk", "7k"};
                boolean hit = false;
                for (String k : keysPkg) {
                    if (lower.contains(k)) {
                        hit = true;
                    }
                }
                for (String k : keysLabel) {
                    if (lowerLabel.contains(k)) {
                        hit = true;
                    }
                }
                if (hit) {
                    pkgs.add(pkg);
                    labels.add(label + "  (" + pkg + ")");
                }
            }
        } catch (Throwable ignored) {
        }
        if (pkgs.isEmpty()) {
            log("FAIL 手机里没有 KSU 管理器，先装一个再来换");
            return;
        }
        for (String l : labels) {
            log("  - " + l);
        }
        final String[] items = labels.toArray(new String[0]);
        ui.post(new Runnable() {
            @Override
            public void run() {
                new AlertDialog.Builder(MainActivity.this)
                        .setTitle("换成哪个管理器？")
                        .setItems(items, new DialogInterface.OnClickListener() {
                            @Override
                            public void onClick(DialogInterface dialog, int which) {
                                doSwitchTo(pkgs.get(which));
                            }
                        })
                        .setNegativeButton("取消", null)
                        .show();
            }
        });
    }

    void doSwitchTo(final String pkg) {
        if (busy) {
            log("正在忙，等当前任务结束");
            return;
        }
        busy = true;
        setBusyUi(true);
        startRunLog("换管理器");
        try {
            log("==== 换到 " + pkg + " ====");
            beginStage(5, 30, 12000, "上传工具资产", "正在推送运行脚本…");
            if (!uploadAll()) {
                finishStage(100, "上传失败", "请检查 Shizuku 授权");
                return;
            }
            String su = suClient();
            if (su == null) {
                log("FAIL 现在没有临时 root：先点「一键提权」或「只取 root」");
                finishStage(100, "没有临时 root", "先取 root 再换管理器");
                return;
            }
            beginStage(30, 90, 90000, "重载 KSU 到新管理器", "正在按 " + labelOf(pkg) + " 的 uid 重新加载…");
            String loaded = sys("grep -c '^kernelsu ' /proc/modules 2>/dev/null");
            String reload = loaded.trim().equals("0") ? "0" : "1";
            log("模块已加载=" + loaded.trim() + "，reload=" + reload);
            ksuBase = 30;
            ksuSpan = 60;
            log("ksu_boot 退出码 " + shRun("cd /data/local/tmp && " + su + " -c 'KSU_RELOAD=" + reload + " KSU_MANAGER_PKG=" + pkg + " KSU_DIR=" + DIR + " sh ksu_boot.sh'", null));
            String tail = sys("tail -n 25 /data/local/tmp/ksu_boot.log 2>/dev/null");
            for (String line : tail.split("\n")) {
                log("  " + line);
            }
            String mu = asRoot("cat /sys/module/kernelsu/parameters/manager_uid 2>/dev/null").trim();
            log("现在 manager_uid = " + (mu.isEmpty() ? "(读不到)" : mu));
            if (tail.contains("ERROR")) {
                log("没换成：看上面 ERROR。若是 rmmod 失败，重启手机后重新取 root 再换");
                finishStage(100, "没换成", "查看日志中的 ERROR");
            } else {
                finishStage(100, "已切换", "去打开 " + pkg + " 看是否认 root");
                log("换好了，去打开 " + pkg + " 看是否认 root");
            }
        } finally {
            busy = false;
            setBusyUi(false);
            saveRunLog();
        }
    }

    void doDiag() {
        log("==== 诊断 ====");
        log("su 客户端: " + suClient());
        log("域(attr/current): " + asRoot("cat /proc/self/attr/current").trim());
        log("id -Z: " + asRoot("id -Z").trim());
        log("getenforce: " + sys("getenforce"));
        log("enforce 值: " + sys("cat /sys/fs/selinux/enforce 2>&1").trim());
        log("写 0 试: " + asRoot("echo 0 > /sys/fs/selinux/enforce; echo rc=$?").trim());
        log("写后 enforce: " + sys("cat /sys/fs/selinux/enforce 2>&1").trim());
        log("sig_enforce: " + sys("cat /sys/module/module/parameters/sig_enforce 2>&1").trim());
        log("modules_disabled: " + sys("cat /proc/sys/kernel/modules_disabled 2>&1").trim());
        log("关 sig_enforce: " + asRoot("echo 0 > /sys/module/module/parameters/sig_enforce 2>&1; echo rc=$?").trim());
        log("已加载模块(前5): " + sys("cat /proc/modules | head -5").replace("\n", " | "));
        log("试 insmod ksushim: " + asRoot("cd /data/local/tmp && insmod ksushim2_patched.ko 2>&1; echo rc=$?").trim());
        log("ksushim 后 /proc/modules: " + sys("grep -c ksushim /proc/modules 2>/dev/null").trim());
        log("dmesg 尾: " + asRoot("dmesg 2>/dev/null | tail -n 12").replace("\n", " | "));
        log("Kaslr 文件: " + sys("ls -l /data/local/tmp/Kaslr.txt /data/local/tmp/pdroot/Kaslr.txt 2>&1").replace("\n", " | "));
        log("su2 目录: " + sys("ls -l /data/local/tmp/su2 /data/local/tmp/su_mnt 2>&1").replace("\n", " | "));
        log("ksu_boot.log 尾:");
        for (String line : sys("grep -E '^\\[20' /data/local/tmp/ksu_boot.log 2>/dev/null | tail -n 30").split("\n")) {
            log("  " + line);
        }
        if (Build.VERSION.SDK_INT >= 29) {
            int pct = progressBar.getProgress();
            if (pct < 100) {
                ui.post(new Runnable() {
                    @Override
                    public void run() {
                        stepTitle.setText("诊断完成");
                        stepDetail.setText("诊断输出已写入日志");
                    }
                });
            }
        }
        log("==== 诊断结束：把这段日志发我 ====");
    }
}
