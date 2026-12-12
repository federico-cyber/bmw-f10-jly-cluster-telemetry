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

function selectedStyle() {
    return controller ? controller.selectedStyle : 99;
}

function selectStyle(id) {
    if (id !== 96 && id !== 97 && id !== 98 && id !== 99) return;
    if (controller) controller.selectStyle(id);
    if (!enabled) setEnabled(true);
}
