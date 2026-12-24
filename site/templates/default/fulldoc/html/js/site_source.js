// The "show source" button of a class: opens below the box the code, which
// module/html/setup.rb has written to a separate file.
(() => {
  const root = new URL("../", document.currentScript.src);

  function load(panel, path) {
    const script = document.createElement("script");
    script.src = new URL(path, root).href;
    script.onload = () => {
      panel.innerHTML = window.siteSource;
      script.remove();
    };
    script.onerror = () => {
      panel.textContent = "Source not available";
    };
    document.head.append(script);
  }

  // On the document: YARD changes page without reloading the scripts.
  document.addEventListener("click", (event) => {
    const button = event.target.closest?.(".site-source-toggle");
    if (!button) return;

    const box = button.closest(".box_info");
    let panel = box.nextElementSibling;
    if (panel?.matches(".site-source")) {
      panel.hidden = !panel.hidden;
    } else {
      panel = document.createElement("div");
      panel.className = "site-source";
      box.after(panel);
      load(panel, button.dataset.source);
    }
    button.textContent = panel.hidden ? "show source" : "hide source";
    button.setAttribute("aria-expanded", String(!panel.hidden));
  });
})();
