.pragma library

// Replacement bars (such as Station) give widgets a shell without a service
// lookup, so the service publishes itself here. Service.qml and BarWidget.qml
// must import this same file: a copy elsewhere would be a separate library.
var active = null

function publish(service) { active = service }
function current() { return active }
// A retired service must not clear a replacement published during hot reload.
function clear(service) { if (active === service) active = null }
