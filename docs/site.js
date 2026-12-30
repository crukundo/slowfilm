"use strict";

const find = selector => document.querySelector(selector);
const strip = find(".strip");
const films = Array.from(strip.querySelectorAll("input"));
const compare = find(".compare");
const prints = [find(".lake img"), find(".window img")];
const camera = find("#camera img");
const stock = find("#stock");
const note = find("#note");
const movement = matchMedia("(prefers-reduced-motion: no-preference)");
const fade = {duration: 240, easing: "ease-out"};
const noFilm = "no-film";

// The film in use. With no film no label is checked, so this is also the film to go back to.
// It starts as the film the page is written with, whatever choice a browser restores on reload.
let chosen = films.find(film => film.defaultChecked);
chosen.checked = true;
let plain = false;
let latest = 0;

// A picture's addresses hold its film's name. Swapping the name gives the same picture in another film.
function setFilm(picture, id) {
  const swap = address => address.replaceAll(picture.dataset.film, id);
  if (picture.srcset) picture.srcset = swap(picture.srcset);
  picture.src = swap(picture.getAttribute("src"));
  picture.dataset.film = id;
}

// Fetch and decode a print in a film before it is shown, so a film never changes to a blank print.
function ready(print, id) {
  const picture = print.cloneNode();
  setFilm(picture, id);
  return picture.decode();
}

// Put a copy of the old print on top and fade it out.
function replace(print, id) {
  if (print.dataset.film === id) return;
  if (movement.matches) {
    const previous = print.cloneNode();
    previous.alt = "";
    print.after(previous);
    previous.animate({opacity: [1, 0]}, fade).onfinish = () => previous.remove();
  }
  setFilm(print, id);
}

async function showFilm() {
  const request = ++latest;
  const id = plain ? noFilm : chosen.value;
  try {
    await Promise.all(prints.map(print => ready(print, id)));
  } catch {
    if (request === latest) stock.textContent = "Preview unavailable";
    return;
  }
  // A newer choice was made while these photos loaded.
  if (request !== latest) return;
  for (const print of prints) replace(print, id);
  stock.textContent = plain ? "No film" : chosen.getAttribute("aria-label");
  note.textContent = plain ? "The same 2 photos with no film." : chosen.dataset.note;
}

// With no film, no label is chosen. The style sheet mutes the labels while the button is pressed.
function setPlain(on) {
  plain = on;
  compare.setAttribute("aria-pressed", String(on));
  chosen.checked = !on;
}

strip.addEventListener("change", event => {
  chosen = event.target;
  setPlain(false);
  // On a phone the labels scroll sideways, so bring the chosen one to the middle.
  chosen.parentElement.scrollIntoView({inline: "center", block: "nearest"});
  showFilm();
});
compare.addEventListener("click", () => {
  setPlain(!plain);
  showFilm();
});

// Start loading a film's photos as a mouse reaches its label, so they are ready by the click.
// A finger on a label may only be scrolling the row, so a touch loads nothing.
function warm(event) {
  const id = event.target === compare ? noFilm : event.target.value;
  if (id && event.pointerType === "mouse") for (const print of prints) ready(print, id).catch(() => {});
}
strip.addEventListener("pointerover", warm);
compare.addEventListener("pointerenter", warm);

const app = find("#app");
const tabs = Array.from(app.querySelectorAll(".tabs button"));
function showScreen(button) {
  for (const tab of tabs) {
    tab.setAttribute("aria-pressed", String(tab === button));
    document.getElementById(tab.getAttribute("aria-controls")).hidden = tab !== button;
  }
}
for (const tab of tabs) tab.addEventListener("click", () => showScreen(tab));
find(".app-open").addEventListener("click", () => {
  // The camera screen in the dialog shows the film that is chosen on the page.
  setFilm(camera, chosen.value);
  showScreen(tabs[0]);
  app.showModal();
});
find(".qr-button").addEventListener("click", () => find("#scan").showModal());
for (const dialog of document.querySelectorAll("dialog")) {
  dialog.querySelector(".close").addEventListener("click", () => dialog.close());
  // A click on the backdrop lands on the dialog itself.
  dialog.addEventListener("click", event => {
    if (event.target === dialog) dialog.close();
  });
}
