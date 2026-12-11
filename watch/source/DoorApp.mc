import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class DoorApp extends Application.AppBase {

    function initialize() {
        AppBase.initialize();
    }

    function getInitialView() {
        var view = new DoorView();
        return [view, new DoorDelegate(view)];
    }
}
