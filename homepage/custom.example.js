// Exemplo sanitizado de script do cliente para o Homepage (config/custom.js)
// Monta dinamicamente o link do terminal a partir do host atual da página.
(function () {
  function terminalUrl() {
    return `http://${window.location.hostname}:7681`;
  }

  function isPlaceholder(href) {
    return typeof href === "string" && /^https?:\/\/host_atual:7681\/?$/i.test(href);
  }

  function updateLinks(root) {
    var links = (root || document).querySelectorAll(
      'a[href*="HOST_ATUAL:7681"], a[href*="host_atual:7681"]'
    );
    for (var i = 0; i < links.length; i++) {
      var a = links[i];
      a.setAttribute("href", terminalUrl());
      a.setAttribute("target", "_blank");
      a.setAttribute("rel", "noopener noreferrer");
    }
  }

  document.addEventListener(
    "click",
    function (event) {
      var a = event.target && event.target.closest ? event.target.closest("a") : null;
      if (a && isPlaceholder(a.getAttribute("href"))) {
        event.preventDefault();
        window.open(terminalUrl(), "_blank", "noopener,noreferrer");
      }
    },
    true
  );

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", function () {
      updateLinks(document);
    });
  } else {
    updateLinks(document);
  }

  var observer = new MutationObserver(function () {
    updateLinks(document);
  });
  observer.observe(document.documentElement, { childList: true, subtree: true });
})();
