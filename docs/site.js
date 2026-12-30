"use strict";

const find = selector => document.querySelector(selector);
const roll = find(".roll");
const compares = document.querySelectorAll(".compare");
const pictures = Array.from(document.querySelectorAll("img[data-film]"));
const stocks = document.querySelectorAll(".stock");
const note = find("#note");
const movement = matchMedia("(prefers-reduced-motion: no-preference)");
const fade = {duration: 240, easing: "ease-out"};
const noFilm = "no-film";

// The film in use. With no film no frame is checked, so this is also the film to go back to.
// It starts as the film the page is written with, whatever choice a browser restores on reload.
let chosen = roll.querySelector("[checked]");
chosen.checked = true;
let plain = false;
let latest = 0;
// The film and the button's state that the pictures last changed to.
let shown = {film: chosen, plain};

// The film a picture should show. A photo has a version with no film. A screen of the app does not.
const due = (picture, film = chosen.value, bare = plain) => bare && picture.closest(".print") ? noFilm : film;

// A picture's addresses hold its film's name. Swapping the name gives the same picture in another film.
function setFilm(picture, id) {
  const swap = address => address.replaceAll(picture.dataset.film, id);
  if (picture.srcset) picture.srcset = swap(picture.srcset);
  picture.src = swap(picture.getAttribute("src"));
  picture.dataset.film = id;
}

// The pictures on the screen or within half a screen of it. A loaded picture further away keeps its old film
// until the page scrolls near it, so choosing a film fetches nothing that is out of sight.
const near = new Set();
const watch = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (!isIntersecting) {
      near.delete(target);
      continue;
    }
    near.add(target);
    if (target.dataset.film !== due(target)) setFilm(target, due(target));
  }
}, {rootMargin: "50% 0px"});
for (const picture of pictures) watch.observe(picture);

// Each picture to change now, with its new film: the ones nearby, and the ones the browser has not loaded yet.
// Those cost nothing to change, as the browser still waits for the page to scroll to them.
const plan = (film, bare) => pictures
  .filter(picture => near.has(picture) || !picture.complete)
  .map(picture => [picture, due(picture, film, bare)])
  .filter(([picture, id]) => picture.dataset.film !== id);

const onScreen = ([picture]) => {
  const box = picture.getBoundingClientRect();
  return box.bottom > 0 && box.top < innerHeight;
};

// Fetch and decode a picture in a film before it is shown, so a film never changes to a blank picture.
function ready([picture, id]) {
  const copy = picture.cloneNode();
  copy.loading = "eager";
  setFilm(copy, id);
  return copy.decode();
}

// Put a copy of the old picture on top and fade it out.
function replace([picture, id]) {
  if (movement.matches) {
    const previous = picture.cloneNode();
    previous.alt = "";
    picture.after(previous);
    previous.animate({opacity: [1, 0]}, fade).onfinish = () => previous.remove();
  }
  setFilm(picture, id);
}

async function showFilm() {
  const request = ++latest;
  const changes = plan(chosen.value, plain);
  const visible = changes.filter(onScreen);
  try {
    await Promise.all(visible.map(ready));
  } catch {
    if (request === latest) undo();
    return;
  }
  // A newer choice was made while these pictures loaded.
  if (request !== latest) return;
  // A picture off the screen has nothing to fade from.
  for (const change of changes) visible.includes(change) ? replace(change) : setFilm(...change);
  shown = {film: chosen, plain};
  for (const stock of stocks) stock.textContent = plain ? "No film" : chosen.getAttribute("aria-label");
  note.textContent = plain ? "The same 2 photos with no film." : chosen.dataset.note;
}

// A picture did not load. Go back to the film the pictures still show, so the choice matches them
// and choosing the same film again is a new try.
function undo() {
  const missing = plain ? "The photos with no film" : chosen.getAttribute("aria-label");
  chosen.checked = false;
  chosen = shown.film;
  setPlain(shown.plain);
  note.textContent = `${missing} did not load. Try again.`;
}

// With no film, no frame is chosen. The style sheet mutes the frames while a button is pressed,
// except the frame of the film to go back to.
function setPlain(on) {
  plain = on;
  for (const compare of compares) compare.setAttribute("aria-pressed", String(on));
  chosen.checked = !on;
  roll.querySelector(".held")?.classList.remove("held");
  chosen.parentElement.classList.toggle("held", on);
}

roll.addEventListener("change", event => {
  chosen = event.target;
  setPlain(false);
  // On a phone the frames scroll sideways, so bring the chosen one to the middle.
  const frame = chosen.parentElement;
  roll.scrollTo({left: frame.offsetLeft - (roll.clientWidth - frame.offsetWidth) / 2});
  showFilm();
});

// Start loading what a click would show as a mouse reaches a frame or a button, so it is ready by the click.
// A finger on a frame may only be scrolling the strip, so a touch loads nothing.
function warm(event) {
  const toggle = event.currentTarget !== roll;
  const film = toggle ? chosen.value : event.target.value;
  if (!film || event.pointerType !== "mouse") return;
  for (const change of plan(film, toggle && !plain).filter(onScreen)) ready(change).catch(() => {});
}
roll.addEventListener("pointerover", warm);
for (const compare of compares) {
  compare.addEventListener("click", () => {
    setPlain(!plain);
    showFilm();
  });
  compare.addEventListener("pointerenter", warm);
}
