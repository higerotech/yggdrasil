package com.higerotech.hlidskjalf;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;
import android.webkit.JavascriptInterface;

import java.util.Locale;

/**
 * La batería de la tablet, para la página del tablero (window.HlidskjalfBateria.estado()).
 *
 * Chrome solo da navigator.getBattery a páginas seguras (https) desde la 103, y el tablero se sirve por
 * http en la LAN: en la tablet de 2026-12-06 (Android 16, Chrome 140) no existe y el aviso de batería
 * no salía nunca. Solo lectura: el WebView no sale del origen del tablero (Tablero.mismoOrigen).
 *
 * Devuelve {"nivel":0.46,"cargando":true,"enchufe":"ac"}, o "" si Android no da el dato. «cargando»
 * tiene el sentido del WebView: hay algo enchufado, cargue o no. La página detecta aparte que baja
 * con el cable puesto (el USB de un PC no da corriente suficiente).
 */
final class Bateria {
    private final Context contexto;

    Bateria(Context contexto) {
        this.contexto = contexto.getApplicationContext();
    }

    @JavascriptInterface
    public String estado() {
        // Difusión persistente: con receptor null no se registra nada, solo se lee el último estado.
        Intent i = contexto.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (i == null) return "";
        int nivel = i.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int escala = i.getIntExtra(BatteryManager.EXTRA_SCALE, -1);
        if (nivel < 0 || escala <= 0) return "";
        int enchufe = i.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0);
        String tipo;
        switch (enchufe) {
            case 0: tipo = "no"; break;
            case BatteryManager.BATTERY_PLUGGED_AC: tipo = "ac"; break;
            case BatteryManager.BATTERY_PLUGGED_USB: tipo = "usb"; break;
            default: tipo = "otro"; break;
        }
        return String.format(Locale.ROOT, "{\"nivel\":%.3f,\"cargando\":%b,\"enchufe\":\"%s\"}",
                Math.min(1.0, (double) nivel / escala), enchufe != 0, tipo);
    }
}
