// CSP forbids inline styles, so widths are applied from data attributes.
document.querySelectorAll('[data-w]').forEach(function (el) {
  el.style.width = Math.max(0, Math.min(100, Number(el.getAttribute('data-w')) || 0)) + '%';
});
