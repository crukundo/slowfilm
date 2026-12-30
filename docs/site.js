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

// The film in use, and whether the 2 photos show no film. The page is written with the first and without the second.
let chosen = roll.querySelector("[checked]");
let plain = false;
let latest = 0;
// The film and the comparison that the pictures last changed to.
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
  note.textContent = plain ? "" : chosen.dataset.note;
}

// A picture did not load. Go back to the film the pictures still show, so the choice matches them
// and choosing the same film again is a new try.
function undo() {
  const missing = plain ? "The photos with no film" : chosen.getAttribute("aria-label");
  setState(shown.film, shown.plain);
  note.textContent = `${missing} did not load. Try again.`;
}

// Set the film and the comparison. The film stays chosen on the strip during a comparison, as the app's screens
// still show it, and each button names the film it brings back. The browser keeps the state with the page's
// place in its history, so Back and reload return to it.
function setState(film, bare) {
  chosen = film;
  chosen.checked = true;
  plain = bare;
  const name = chosen.getAttribute("aria-label");
  for (const compare of compares) {
    compare.classList.toggle("on", plain);
    compare.lastElementChild.textContent = plain ? `Show ${name}` : "Compare";
    compare.setAttribute("aria-label", plain ? `Show ${name}` : "Compare with no film");
  }
  history.replaceState({film: chosen.value, plain}, "");
}

roll.addEventListener("change", event => {
  setState(event.target, false);
  // On a phone the frames scroll sideways, so bring the chosen one to the middle.
  const frame = chosen.parentElement;
  roll.scrollTo({left: frame.offsetLeft - (roll.clientWidth - frame.offsetWidth) / 2});
  showFilm();
});
// Choosing the film already in use ends a comparison. It changes no frame, so only the click tells of it.
roll.addEventListener("click", event => {
  if (!plain || event.target !== chosen) return;
  setState(chosen, false);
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
    setState(chosen, !plain);
    showFilm();
  });
  compare.addEventListener("pointerenter", warm);
}

// A finished roll opens as negatives and develops as a wave, as in the app. With reduced motion,
// or with no script, the roll is simply developed.
const sheet = find(".sheet");
if (movement.matches) {
  const negatives = document.createElement("div");
  negatives.className = "negatives";
  const mono = sheet.dataset.mono.split(" ");
  for (let place = 0; place < 12; place++) {
    const negative = document.createElement("i");
    negative.style.setProperty("--column", place % 4);
    negative.style.setProperty("--row", Math.floor(place / 4));
    negative.classList.toggle("mono", mono.includes(String(place + 1)));
    negatives.append(negative);
  }
  // Develop as the roll's middle row rises clear of the bottom fifth of the screen. By then the roll has been
  // seen as negatives on its way up, and it sits where the eye is. A short screen cannot hold the whole roll,
  // so 1 small frame is watched and not the roll.
  const develop = new IntersectionObserver(([entry]) => {
    if (entry.intersectionRatio === 1) negatives.classList.add("developing");
  }, {rootMargin: "-15% 0px -20% 0px", threshold: 1});
  // Lay the negatives as the roll comes near, once its picture has loaded, so they fetch nothing early.
  // When the roll is far away again, make it negatives once more, so the next visit to it develops too.
  const lay = new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting) return negatives.classList.remove("developing");
    if (negatives.isConnected) return;
    const picture = sheet.firstElementChild;
    const place = () => {
      sheet.append(negatives);
      develop.observe(negatives.children[4]);
    };
    picture.complete ? place() : picture.addEventListener("load", place, {once: true});
  }, {rootMargin: "50% 0px"});
  lay.observe(sheet);
}

// Come back to the film this visit last chose, or start with the film the page is written with.
const kept = history.state;
const keptFilm = Array.from(roll.querySelectorAll("input")).find(film => film.value === kept?.film);
if (keptFilm) {
  setState(keptFilm, kept.plain === true);
  showFilm();
} else {
  chosen.checked = true;
}
