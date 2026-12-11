import Toybox.Attention;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

class DoorDelegate extends WatchUi.BehaviorDelegate {

    var view;
    var timer;

    function initialize(v) {
        BehaviorDelegate.initialize();
        view = v;
    }

    // Botón START/GPS: dispara la apertura
    function onSelect() {
        if (view.state == STATE_SENDING) {
            return true; // evita doble envío
        }
        view.setState(STATE_SENDING, "");

        var url = WatchUi.loadResource(Rez.Strings.ApiUrl);
        var token = WatchUi.loadResource(Rez.Strings.ApiToken);
        var options = {
            :method => Communications.HTTP_REQUEST_METHOD_POST,
            :headers => {
                "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON,
                "Authorization" => "Bearer " + token
            },
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
        };
        Communications.makeWebRequest(url, {}, options, method(:onResponse));
        return true;
    }

    function onResponse(code, data) {
        if (code == 200) {
            view.setState(STATE_OK, "");
            vibrate(200);
            // cierra la app sola a los 2 s
            timer = new Timer.Timer();
            timer.start(method(:closeApp), 2000, false);
        } else {
            view.setState(STATE_ERROR, describe(code));
            vibrate(800);
        }
    }

    function closeApp() {
        WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
    }

    function describe(code) {
        if (code == -104) { return "Sin conexion al telefono"; }
        if (code == -2 || code == -3) { return "Telefono no responde"; }
        if (code == 401) { return "Token invalido"; }
        if (code == 429) { return "Espera unos segundos"; }
        if (code == 502) { return "Apagador sin respuesta"; }
        return "Codigo " + code;
    }

    function vibrate(ms) {
        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(75, ms)]);
        }
    }
}
