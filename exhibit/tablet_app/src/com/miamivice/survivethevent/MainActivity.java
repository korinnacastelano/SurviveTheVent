package com.miamivice.survivethevent;

import android.app.Activity;
import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.wifi.WifiManager;
import android.net.wifi.WifiNetworkSpecifier;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.TextView;

import java.net.InetSocketAddress;
import java.net.Socket;

/**
 * Survive the Vent, tablet app (Team Miami Vice, GE 1501 Project 2).
 *
 * Shows the exhibit's game, which the Pico W serves as a web page at http://192.168.4.1 on its own WiFi
 * network SurviveTheVent. This app is only the frame around that page:
 *   - full screen, screen kept on, landscape, the back button does nothing
 *   - joins SurviveTheVent by itself (the first time, Android asks once to allow it)
 *   - while the exhibit can't be reached it says why, in plain words, and keeps trying
 *   - sound plays without a first tap
 *   - shows on top of the lock screen, so a locked tablet goes straight to the game when it wakes
 * The game's own dev mode is still 5 taps on the top left corner.
 */
public class MainActivity extends Activity {
    static final String SSID = "SurviveTheVent";
    static final String PASSWORD = "miamivice";
    static final String HOST = "192.168.4.1";
    static final String URL = "http://" + HOST + "/";

    WebView web;
    TextView status;
    Handler ui = new Handler(Looper.getMainLooper());
    ConnectivityManager cm;
    WifiManager wifi;
    boolean pageUp = false;          // the game page is loaded and showing
    boolean loading = false;
    boolean asked = false;           // asked Android to join SurviveTheVent
    long askedAt = 0;                // when, or when Android last answered
    Network exhibitNet = null;       // the network Android gave us for that request
    long lookingSince = 0;
    volatile String detail = "";       // where the connection stands, for the small line at the bottom
    TextView note;
    volatile boolean haveWifi = false;   // the tablet is on some WiFi network
    ConnectivityManager.NetworkCallback joinCallback;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        // show the game on top of the lock screen and light the screen when the app comes up, so the
        // exhibit never asks a visitor for the tablet's password (and they can't get past the game to it)
        setShowWhenLocked(true);
        setTurnScreenOn(true);
        cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
        wifi = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(4, 8, 26));
        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);      // the ocean sound starts by itself
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);
        s.setSupportZoom(false);
        s.setTextZoom(100);
        web.setBackgroundColor(Color.rgb(4, 8, 26));
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.addJavascriptInterface(new Object() {          // lets the page's dev mode close this app
            @android.webkit.JavascriptInterface
            public void closeApp() {
                ui.post(() -> finishAndRemoveTask());
            }
        }, "STVApp");
        web.setWebChromeClient(new WebChromeClient());     // lets the page's confirm boxes (dev mode) show
        web.setWebViewClient(new WebViewClient() {
            boolean failed;

            @Override
            public void onPageStarted(WebView v, String url, android.graphics.Bitmap icon) {
                failed = false;
            }

            @Override
            public void onReceivedError(WebView v, WebResourceRequest req, WebResourceError err) {
                if (req.isForMainFrame()) {
                    failed = true;
                    pageLost();
                }
            }

            @Override
            public void onPageFinished(WebView v, String url) {
                loading = false;
                if (!failed && url.startsWith("http://" + HOST)) {
                    pageUp = true;
                    note.setVisibility(View.GONE);
                    status.setVisibility(View.GONE);
                    web.setVisibility(View.VISIBLE);
                }
            }
        });
        web.setVisibility(View.INVISIBLE);
        root.addView(web, new FrameLayout.LayoutParams(-1, -1));

        status = new TextView(this);
        status.setTextColor(Color.WHITE);
        status.setTextSize(26);
        status.setTypeface(Typeface.MONOSPACE);
        status.setGravity(Gravity.CENTER);
        status.setLineSpacing(0, 1.3f);
        status.setPadding(80, 40, 80, 40);
        root.addView(status, new FrameLayout.LayoutParams(-1, -1));
        note = new TextView(this);               // small dim line: where the connection stands
        note.setTextColor(Color.rgb(110, 120, 150));
        note.setTextSize(13);
        note.setTypeface(Typeface.MONOSPACE);
        note.setGravity(Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM);
        note.setPadding(0, 0, 0, 36);
        note.setVisibility(View.GONE);
        root.addView(note, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);
        say("SURVIVE THE VENT\n\nStarting...");
    }

    @Override
    protected void onResume() {
        super.onResume();
        hideBars();
        lookingSince = System.currentTimeMillis();
        ui.removeCallbacks(watch);
        ui.post(watch);
    }

    @Override
    protected void onPause() {
        super.onPause();
        ui.removeCallbacks(watch);
    }

    @Override
    public void onWindowFocusChanged(boolean has) {
        super.onWindowFocusChanged(has);
        if (has) {
            hideBars();
        }
    }

    @Override
    public boolean onKeyDown(int key, KeyEvent e) {
        if (key == KeyEvent.KEYCODE_BACK) return true;     // back does nothing
        return super.onKeyDown(key, e);
    }

    void hideBars() {
        // hide the status bar and the navigation bar, and use the whole screen, cutout edge included
        try {
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            getWindow().setAttributes(lp);
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                getWindow().setDecorFitsSystemWindows(false);
                android.view.WindowInsetsController c = getWindow().getInsetsController();
                if (c != null) {
                    c.setSystemBarsBehavior(android.view.WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                    c.hide(android.view.WindowInsets.Type.systemBars());
                }
            }
        } catch (Exception e) {
            // older way below still applies
        }
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                | View.SYSTEM_UI_FLAG_LAYOUT_STABLE);
    }

    void say(String text) {
        status.setText(text);
        status.setVisibility(View.VISIBLE);
    }

    void pageLost() {
        pageUp = false;
        loading = false;
        web.setVisibility(View.INVISIBLE);
        lookingSince = System.currentTimeMillis();
        say("SURVIVE THE VENT\n\nLooking for the exhibit...");
    }

    /** Every 2 seconds: if the game isn't showing, find the exhibit and load it; if it is, check it is still there. */
    final Runnable watch = new Runnable() {
        @Override
        public void run() {
            if (pageUp) {                                  // the game is showing: nothing to look for
                hideBars();
                ui.postDelayed(this, 2000);
                return;
            }
            new Thread(() -> {
                final boolean wifiOn = wifi.isWifiEnabled();
                // try every WiFi network the tablet holds (the one Android gave this app first), and use
                // whichever reaches the exhibit: a network handle goes stale when the exhibit restarts
                Network found = null;
                java.util.ArrayList<Network> tries = new java.util.ArrayList<>();
                if (exhibitNet != null) tries.add(exhibitNet);
                for (Network n : cm.getAllNetworks()) {
                    NetworkCapabilities c = cm.getNetworkCapabilities(n);
                    if (c != null && c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !tries.contains(n)) tries.add(n);
                }
                for (Network n : tries) {
                    if (reachable(n)) {
                        found = n;
                        break;
                    }
                }
                final Network net = found;
                final boolean reach = found != null;
                haveWifi = !tries.isEmpty();
                String where = "no wifi network yet";
                for (Network n : tries) {
                    android.net.LinkProperties lp = cm.getLinkProperties(n);
                    String addr = null;
                    if (lp != null) {
                        for (android.net.LinkAddress la : lp.getLinkAddresses()) {
                            if (la.getAddress() instanceof java.net.Inet4Address) addr = la.getAddress().getHostAddress();
                        }
                    }
                    where = addr == null ? "on wifi, waiting for an address from the exhibit"
                            : addr.startsWith("192.168.4.") ? "on the exhibit's wifi (" + addr + "), no answer from the exhibit yet"
                            : "on a different wifi network (" + addr + ")";
                }
                detail = wifiOn ? where : "wifi is off";
                ui.post(() -> { hideBars(); step(wifiOn, net, reach); });   // bars come back after system prompts
            }).start();
            ui.postDelayed(this, pageUp ? 2000 : 1000);   // look twice as often while the game isn't up
        }
    };

    int misses = 0;

    void step(boolean wifiOn, Network net, boolean reach) {
        if (pageUp) return;
        if (reach) {
            cm.bindProcessToNetwork(net);                 // the page loads over the exhibit's WiFi, internet or not
            if (!loading) {
                loading = true;
                say("SURVIVE THE VENT\n\nFound the exhibit. Loading the game...");
                web.loadUrl(URL);
            }
            return;
        }
        long waited = (System.currentTimeMillis() - lookingSince) / 1000;
        if (!wifiOn) {
            say("SURVIVE THE VENT\n\nThis tablet's WiFi is off.");
            return;
        }
        // SurviveTheVent is saved on the tablet, so Android joins it by itself and that is the steady way.
        // Only if the tablet has had no WiFi at all for 25 s does this app ask Android for it directly.
        if (!asked && !haveWifi && waited >= 25) join();
        // Joining takes the tablet 10 to 20 s, so a request is left alone while it is working. It is only
        // dropped and asked again if Android has said nothing for 60 s, or gave us a network that has not
        // reached the exhibit for 30 s.
        long quiet = (System.currentTimeMillis() - askedAt) / 1000;
        if (asked && joinCallback != null && ((exhibitNet == null && quiet >= 60) || (exhibitNet != null && quiet >= 30))) {
            exhibitNet = null;
            retryJoin();
        }
        long secs = (System.currentTimeMillis() - lookingSince) / 1000;
        say("SURVIVE THE VENT\n\nLooking for the exhibit...");
        note.setText(detail + "  \u00b7  " + secs + " s");
        note.setVisibility(View.VISIBLE);
    }

    boolean reachable(Network n) {
        try (Socket s = n.getSocketFactory().createSocket()) {
            s.connect(new InetSocketAddress(HOST, 80), 2500);
            s.setSoTimeout(2500);
            s.getOutputStream().write("GET /ping HTTP/1.0\r\n\r\n".getBytes());
            return s.getInputStream().read() >= 0;         // any answer at all means the exhibit is there
        } catch (Exception e) {
            return false;
        }
    }

    /** Ask Android to join SurviveTheVent for this app (a network with no internet, which is fine here). */
    void join() {
        asked = true;
        askedAt = System.currentTimeMillis();
        try {
            WifiNetworkSpecifier spec = new WifiNetworkSpecifier.Builder()
                    .setSsid(SSID).setWpa2Passphrase(PASSWORD).build();
            NetworkRequest req = new NetworkRequest.Builder()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .setNetworkSpecifier(spec).build();
            joinCallback = new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network n) {
                    askedAt = System.currentTimeMillis();
                    exhibitNet = n;
                }

                @Override
                public void onLost(Network n) {
                    exhibitNet = null;
                    retryJoin();
                }

                @Override
                public void onUnavailable() {
                    retryJoin();
                }
            };
            cm.requestNetwork(req, joinCallback);
        } catch (Exception e) {
            asked = false;
        }
    }

    void retryJoin() {
        try {
            if (joinCallback != null) cm.unregisterNetworkCallback(joinCallback);
        } catch (Exception e) {
            // already gone
        }
        joinCallback = null;
        ui.postDelayed(() -> asked = false, 1000);        // the watch loop asks again at its next turn
    }
}
