// La ricerca del sito: un pulsante nella barra in alto e una finestra con i
// risultati. L'indice (js/search_index.js) lo genera fulldoc/html/setup.rb.
(() => {
  const root = new URL("../", document.currentScript.src);
  const types = ["class", "module", "method", "constant", "page"];
  const filters = { All: types, Classes: ["class", "module"], Methods: ["method"], Constants: ["constant"], Pages: ["page"] };
  const limit = 50;
  const icon =
    '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.35-4.35"/></svg>';
  let dialog, input, filter, list, entries;
  let selected = -1;

  function build() {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "site-search-button";
    button.title = "Search (/)";
    button.innerHTML = `${icon}<span>search</span>`;
    button.addEventListener("click", open);
    document.querySelector(".yard-galtzo-wordmark").after(button);

    const choices = Object.keys(filters)
      .map((name) => `<label><input type="radio" name="site-search-filter" value="${name}"${name === "All" ? " checked" : ""}><span>${name}</span></label>`)
      .join("");
    dialog = document.createElement("dialog");
    dialog.className = "site-search";
    dialog.setAttribute("aria-label", "Search");
    dialog.innerHTML = `<div class="site-search-field">${icon}<input type="text" role="combobox" aria-label="Search" aria-autocomplete="list" aria-controls="site-search-results" aria-expanded="false" placeholder="Search (/) for a class, method, ..." autocomplete="off" spellcheck="false"></div><fieldset class="site-search-filter" aria-label="Filter">${choices}</fieldset><ul id="site-search-results" role="listbox" aria-label="Results"></ul>`;
    document.body.append(dialog);
    input = dialog.querySelector("input");
    filter = dialog.querySelector("fieldset");
    list = dialog.querySelector("ul");

    input.addEventListener("input", render);
    filter.addEventListener("change", render);
    // Dopo un clic (detail > 0, con i tasti è 0) si continua a scrivere.
    filter.addEventListener("click", (event) => {
      if (event.detail) setTimeout(() => input.focus());
    });
    dialog.addEventListener("keydown", onKey);
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog) dialog.close();
    });
    list.addEventListener("click", (event) => {
      const link = event.target.closest("a");
      if (!link || event.ctrlKey || event.metaKey || event.shiftKey) return;
      event.preventDefault();
      visit(link);
    });
    document.addEventListener("keydown", (event) => {
      if (event.key !== "/" || event.ctrlKey || event.metaKey || event.altKey) return;
      if (dialog.open || event.target.closest?.("input, textarea, select")) return;
      event.preventDefault();
      open();
    });
  }

  function open() {
    dialog.showModal();
    input.select();
    if (entries) return;

    entries = [];
    const script = document.createElement("script");
    script.src = new URL("js/search_index.js", root).href;
    script.onload = () => {
      entries = window.siteSearchIndex.map(([type, path, url, owner, summary]) => ({
        type, path, url, owner, summary,
        name: path.split(/::|#|\./).pop().toLowerCase(),
        text: path.toLowerCase(),
      }));
      render();
    };
    document.head.append(script);
  }

  // Più basso è il numero, più in alto sta la voce; null = non corrisponde.
  function rank(entry, query, words) {
    if (!words.every((word) => entry.text.includes(word))) return null;
    if (entry.name === query || entry.text === query) return 0;
    if (entry.name.startsWith(query)) return 1;
    if (entry.name.includes(query)) return 2;
    return entry.text.includes(query) ? 3 : 4;
  }

  function search(query) {
    const words = query.split(/\s+/);
    const wanted = filters[filter.querySelector(":checked").value];
    return entries
      .filter((entry) => wanted.includes(entry.type))
      .map((entry) => ({ entry, rank: rank(entry, query, words) }))
      .filter((match) => match.rank !== null)
      .sort((a, b) =>
        a.rank - b.rank ||
        types.indexOf(a.entry.type) - types.indexOf(b.entry.type) ||
        a.entry.path.length - b.entry.path.length ||
        a.entry.path.localeCompare(b.entry.path))
      .slice(0, limit)
      .map((match) => match.entry);
  }

  function element(tag, className, text) {
    const node = document.createElement(tag);
    node.className = className;
    node.textContent = text;
    return node;
  }

  function render() {
    const query = input.value.trim().toLowerCase();
    const found = query ? search(query) : [];
    list.replaceChildren(...found.map((entry, index) => {
      const item = document.createElement("li");
      const link = document.createElement("a");
      item.id = `site-search-${index}`;
      item.setAttribute("role", "option");
      link.href = new URL(entry.url, root).href;
      link.tabIndex = -1;
      link.dataset.owner = entry.owner ?? "";
      link.append(element("span", "site-search-path", entry.path), element("span", "site-search-type", entry.type));
      if (entry.summary) link.append(element("span", "site-search-summary", entry.summary));
      item.append(link);
      return item;
    }));
    if (query && !found.length) list.append(element("li", "site-search-empty", "No results"));
    input.setAttribute("aria-expanded", String(found.length > 0));
    list.scrollTop = 0;
    select(found.length ? 0 : -1);
  }

  function select(index) {
    list.querySelector("[aria-selected]")?.removeAttribute("aria-selected");
    selected = index;
    const item = list.querySelector(`#site-search-${index}`);
    if (!item) return input.removeAttribute("aria-activedescendant");
    item.setAttribute("aria-selected", "true");
    item.scrollIntoView({ block: "nearest" });
    input.setAttribute("aria-activedescendant", item.id);
  }

  function onKey(event) {
    const count = list.querySelectorAll("a").length;
    if (!count) return;
    if (event.key === "ArrowDown") select((selected + 1) % count);
    else if (event.key === "ArrowUp") select((selected - 1 + count) % count);
    else if (event.key === "Enter") visit(list.querySelector(`#site-search-${selected} a`));
    else return;
    event.preventDefault();
  }

  // Come un clic nell'elenco laterale: YARD cambia la pagina senza ricaricare
  // la barra, e l'elenco si apre sulla classe.
  function visit(link) {
    dialog.close();
    window.postMessage({ action: "navigate", url: link.href }, "*");
    if (link.dataset.owner) {
      document.querySelector("#nav")?.contentWindow.postMessage({ action: "expand", path: link.dataset.owner }, "*");
    }
  }

  document.addEventListener("DOMContentLoaded", build);
})();
