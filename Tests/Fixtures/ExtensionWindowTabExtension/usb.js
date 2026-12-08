var said = [];
function settle(kind, promise) {
  promise.then(function () { said.push(kind + ':picked'); }, function (e) { said.push(kind + ':' + e.name); });
  return kind + ' asked';
}
