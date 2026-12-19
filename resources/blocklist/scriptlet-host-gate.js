/* Shared by FilterPageScripts.swift and Tests/ScriptletTests.js. */
(function craScriptletHostGate(exact, wildcard) {
    var l = String(location && location.hostname || '').toLowerCase();
    if (!l) return false;
    for (var i = 0; i < exact.length; i++) {
        var h = exact[i];
        if (l === h || l.endsWith('.' + h)) return true;
    }
    for (var i = 0; i < wildcard.length; i++) {
        var p = wildcard[i] + '.';
        if (l.startsWith(p) || l.indexOf('.' + p) >= 0) return true;
    }
    return false;
})
