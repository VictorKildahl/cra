// A stand-in for the script of Evolution ADV's full-page ad (#2724): it takes every click on a link, whatever keys are
// held, and once its ad doesn't come it loads the link in the same tab.
document.addEventListener("click", event => {
  const link = event.target.closest("a");
  if (!link) return;
  event.preventDefault();
  setTimeout(() => { location.href = link.href; }, 300);
});
