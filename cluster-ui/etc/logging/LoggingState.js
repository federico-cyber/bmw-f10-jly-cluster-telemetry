.pragma library

var enabled = false;
var controller = null;

function setController(ctrl) {
    controller = ctrl;
}

function isEnabled() {
    return enabled;
}

function setEnabled(val) {
    var b = !!val;
    enabled = b;
    if (controller && typeof controller.applyLoggingEnabled === "function") {
        controller.applyLoggingEnabled(b ? 1 : 0);
    }
}
