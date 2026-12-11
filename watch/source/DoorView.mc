import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Timer;
import Toybox.WatchUi;

// Estados de la pantalla
enum {
    STATE_READY,
    STATE_SENDING,
    STATE_OK,
    STATE_ERROR
}

// Diseño "Instrumento": un aro de 60 marcas como el bisel de un reloj técnico
// y una puerta dibujada con línea fina.
//   listo     -> marcas apagadas, puerta blanca, "Abrir"
//   abriendo  -> las marcas se encienden en amarillo una a una, "Abriendo"
//   abierta   -> todas verdes, puerta con la hoja abierta, "Abierta"
//   error     -> todas rojas, puerta con "!", "Error" y el mensaje
// Todo se calcula a partir del tamaño de la pantalla (diseñado sobre 390 px).
class DoorView extends WatchUi.View {

    const TICKS = 60;
    const COLOR_DIM = 0x2B2F31;
    const COLOR_MUTED = 0x8B9499;
    const COLOR_DOOR_OK = 0x0B3B1E;
    const COLOR_ERR_TEXT = 0xFF9A92;

    var state = STATE_READY;
    var detail = "";
    var lit = 0;               // cuántas marcas están encendidas
    var spinTimer = null;

    function initialize() {
        View.initialize();
    }

    function setState(newState, newDetail) {
        state = newState;
        detail = newDetail;
        if (state == STATE_SENDING) {
            lit = 0;
            startSpin();
        } else {
            stopSpin();
            lit = (state == STATE_READY) ? 0 : TICKS;
        }
        WatchUi.requestUpdate();
    }

    function onShow() {
        if (state == STATE_SENDING) {
            startSpin();
        }
    }

    function onHide() {
        stopSpin();
    }

    function startSpin() {
        if (spinTimer == null) {
            spinTimer = new Timer.Timer();
            spinTimer.start(method(:onSpin), 60, true);
        }
    }

    function stopSpin() {
        if (spinTimer != null) {
            spinTimer.stop();
            spinTimer = null;
        }
    }

    // Enciende las marcas poco a poco, sin llegar al final hasta que responda el servidor
    function onSpin() as Void {
        if (lit < 54) {
            lit += 2;
        }
        WatchUi.requestUpdate();
    }

    function stateColor() {
        if (state == STATE_SENDING) { return Graphics.COLOR_YELLOW; }
        if (state == STATE_OK) { return Graphics.COLOR_GREEN; }
        if (state == STATE_ERROR) { return Graphics.COLOR_RED; }
        return Graphics.COLOR_WHITE;
    }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var color = stateColor();
        var center = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();

        drawTicks(dc, w, h, color);

        // Rótulo superior
        dc.setColor(COLOR_MUTED, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.25, Graphics.FONT_XTINY, "PUERTA", center);

        drawDoor(dc, w, h, color);

        // Palabra principal y texto de apoyo
        var word = "Abrir";
        var sub = WatchUi.loadResource(Rez.Strings.Hint);
        var subColor = COLOR_MUTED;
        if (state == STATE_SENDING) {
            word = "Abriendo";
            sub = "Un momento";
        } else if (state == STATE_OK) {
            word = "Abierta";
            sub = "Puerta abierta";
            subColor = Graphics.COLOR_GREEN;
        } else if (state == STATE_ERROR) {
            word = "Error";
            sub = detail;
            subColor = COLOR_ERR_TEXT;
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.69, Graphics.FONT_LARGE, word, center);
        dc.setColor(subColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 0.80, Graphics.FONT_XTINY, sub, center);
    }

    // Aro de 60 marcas: las primeras "lit" van de color, el resto apagadas
    function drawTicks(dc, w, h, color) {
        var cx = w / 2;
        var cy = h / 2;
        var half = w / 2.0;
        var rIn = half * 0.856;
        var rOut = half * 0.949;
        var pen = (w * 0.008).toNumber();
        if (pen < 2) { pen = 2; }
        dc.setPenWidth(pen);
        for (var i = 0; i < TICKS; i++) {
            var a = i * 2.0 * Math.PI / TICKS;   // 0 = arriba, sentido de las agujas
            var s = Math.sin(a);
            var c = Math.cos(a);
            dc.setColor((i < lit) ? color : COLOR_DIM, Graphics.COLOR_TRANSPARENT);
            dc.drawLine((cx + rIn * s).toNumber(), (cy - rIn * c).toNumber(),
                        (cx + rOut * s).toNumber(), (cy - rOut * c).toNumber());
        }
        dc.setPenWidth(1);
    }

    // Puerta en línea fina; cambia según el estado
    function drawDoor(dc, w, h, color) {
        var x = (w * 0.423).toNumber();
        var y = (h * 0.303).toNumber();
        var dw = (w * 0.154).toNumber();
        var dh = (h * 0.267).toNumber();
        var r = (w * 0.018).toNumber();
        var pen = (w * 0.013).toNumber();
        if (pen < 2) { pen = 2; }

        if (state == STATE_OK) {
            // hueco oscuro-verde y hoja abierta en perspectiva
            dc.setColor(COLOR_DOOR_OK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x, y, dw, dh, r);
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.fillPolygon([
                [x, y],
                [x + (dw * 0.53).toNumber(), y + (dh * 0.106).toNumber()],
                [x + (dw * 0.53).toNumber(), y + (dh * 0.913).toNumber()],
                [x, y + dh]
            ]);
        }

        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        dc.drawRoundedRectangle(x, y, dw, dh, r);
        dc.setPenWidth(1);

        if (state == STATE_ERROR) {
            // signo de exclamación dentro de la puerta
            var bx = (w * 0.492).toNumber();
            var bw = (w * 0.016).toNumber();
            if (bw < 3) { bw = 3; }
            dc.fillRoundedRectangle(bx, (h * 0.354).toNumber(), bw, (h * 0.103).toNumber(), bw / 2);
            dc.fillCircle(w / 2, (h * 0.503).toNumber(), (w * 0.012).toNumber() + 1);
        } else if (state != STATE_OK) {
            // manija
            dc.fillCircle((w * 0.541).toNumber(), (h * 0.441).toNumber(), (w * 0.012).toNumber() + 1);
        }
    }
}
