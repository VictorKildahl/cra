// popup.html?slow=<origin>: still loading until the fixture server answers, 4 s later.
const slow = new URLSearchParams(location.search).get('slow');
if (slow) {
  const img = document.createElement('img');
  img.src = `${slow}/page.html?n=unlock-popup-image&delay=4`;
  img.width = img.height = 1;
  document.body.appendChild(img);
}
