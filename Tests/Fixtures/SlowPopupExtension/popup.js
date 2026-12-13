// popup.html?slow=<origin>: still loading until the fixture server answers, 5 s later.
const slow = new URLSearchParams(location.search).get('slow');
if (slow) {
  const img = document.createElement('img');
  img.src = `${slow}/page.html?n=slow-popup-image&delay=5`;
  img.width = img.height = 1;
  document.body.appendChild(img);
}
