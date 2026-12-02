"use strict";

(() => {
    const comparison = document.querySelector(".preset-comparison");
    const picker = comparison.querySelector(".preset-picker");
    const grid = comparison.querySelector(".preset-grid");
    const status = comparison.querySelector("output");
    const first = picker.elements.first;
    const second = picker.elements.second;
    const showAll = picker.querySelector("button[type=button]");
    const cards = Array.from(grid.children);
    const names = cards.map(card => card.querySelector("strong").textContent);

    for (const menu of [first, second]) {
        names.forEach((name, index) => menu.add(new Option(name, index)));
        menu.addEventListener("change", () => second.setCustomValidity(""));
    }
    second.selectedIndex = 1;

    picker.addEventListener("submit", event => {
        event.preventDefault();
        if (first.value === second.value) {
            second.setCustomValidity("Choose two different presets.");
            second.reportValidity();
            return;
        }
        const selected = [cards[first.value], cards[second.value]];
        cards.forEach(card => { card.hidden = !selected.includes(card); });
        grid.append(...selected);
        status.textContent = `Showing ${names[first.value]} and ${names[second.value]}.`;
        showAll.disabled = false;
    });

    showAll.addEventListener("click", () => {
        cards.forEach(card => { card.hidden = false; });
        grid.append(...cards);
        second.setCustomValidity("");
        status.textContent = "Showing all six presets.";
        showAll.disabled = true;
    });

    picker.hidden = false;
})();
