(() => {
  const year = document.querySelector("#home-year");
  if (year) year.textContent = new Date().getFullYear();

  const artwork = [
    "curl.png",
    "squat-fibers-forward-head.png",
    "running-fibers.png",
    "martial-arts-fibers.png",
    "female-lunge-fibers.png",
    "shoulder-press-fibers.png",
    "torso-front-study.png",
    "torso-back-study.png",
    "torso-side-study.png",
    "legs-study.png",
    "quads-study.png",
    "glutes-hamstrings-study.png",
    "calves-study.png"
  ];
  const artworkImage = document.querySelector("#home-art-image");
  let previousArtwork = null;
  try {
    const saved = window.sessionStorage.getItem("fwb-home-artwork");
    if (saved !== null) previousArtwork = Number(saved);
  } catch (_error) {
    // The initial artwork still works when session storage is unavailable.
  }
  const choices = artwork.map((_, index) => index).filter(index => index !== previousArtwork);
  const selectedArtwork = previousArtwork === null ? 0 : choices[Math.floor(Math.random() * choices.length)];
  if (artworkImage) artworkImage.src = `images/home/anatomy/${artwork[selectedArtwork]}`;
  try {
    window.sessionStorage.setItem("fwb-home-artwork", String(selectedArtwork));
  } catch (_error) {
    // Artwork rotation is optional when browser storage is unavailable.
  }
})();
