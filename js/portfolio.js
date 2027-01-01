// Cover demo for portfolio.html. Runs the site's own workout generator.
{
  const engine = window.FWB_WORKOUT_GENERATOR;
  const { library, regions } = window.PORTFOLIO_DATA;
  const byId = (id) => document.getElementById(id);
  const model = byId("model"), map = byId("map"), lines = byId("lines"), tip = byId("tip");
  const SVG = "http://www.w3.org/2000/svg";
  const PRESETS = [["full_body", "Full body"], ["upper_body", "Upper body"], ["lower_body", "Lower body"], ["core", "Core"]];
  const SETUP = [["minutes", 20, "20 min"], ["minutes", 45, "45 min"], ["gear", "gym", "Full gym"], ["gear", "dumbbells", "Dumbbells"]];
  const GEAR = { gym: ["full_gym"], dumbbells: ["dumbbell", "bench"] };
  const HINT = "Tap an exercise to swap it.";
  const state = { focus: "full_body", muscles: [], minutes: 45, gear: "gym", seed: 1, workout: null };

  const layers = Object.fromEntries(Object.keys(regions).map((muscle, index) => {
    const image = new Image();
    Object.assign(image, { src: `images/portfolio/${muscle}.webp`, alt: "", className: "lit" });
    image.style.transitionDelay = `${index * 35}ms`;
    map.before(image);
    return [muscle, image];
  }));
  // Lats sit over the back outline, so the larger back region goes underneath.
  Object.entries(regions).sort(([a], [b]) => (b === "back") - (a === "back")).forEach(([muscle, shapes]) => shapes.forEach((points) => {
    const shape = document.createElementNS(SVG, "polygon");
    shape.setAttribute("points", points.map((point) => point.join()).join(" "));
    shape.addEventListener("click", () => pick(muscle));
    map.append(shape);
  }));

  function light(only) {
    const worked = state.workout.exercises.map((exercise) => exercise.primary_muscle);
    for (const [muscle, image] of Object.entries(layers)) {
      const on = worked.includes(muscle) || worked.includes("full_body");
      image.classList.toggle("on", on);
      image.classList.toggle("dim", on && Boolean(only) && only !== muscle && only !== "full_body");
    }
  }

  function options() {
    return { library, history: [], focus: state.focus, selectedMuscles: state.muscles, equipment: GEAR[state.gear],
      minutes: state.minutes, intensity: "moderate", seed: `cover-${state.seed}` };
  }

  function build(previous) {
    let note = HINT;
    try {
      state.workout = engine.generate(options());
    } catch (error) {
      // Dumbbells alone cannot train every muscle, so fall back to the full gym and say so.
      if (state.gear === "dumbbells") {
        state.gear = "gym";
        note = "Dumbbells can’t cover that, so this uses the full gym.";
      }
      try {
        state.workout = engine.generate(options());
      } catch (reason) {
        if (previous) Object.assign(state, previous);
        note = reason.message;
      }
    }
    render(note);
  }

  function change(next) {
    const { focus, muscles, minutes, gear, seed } = state;
    Object.assign(state, next);
    build({ focus, muscles, minutes, gear, seed });
  }

  function pick(muscle) {
    const muscles = state.muscles.includes(muscle) ? state.muscles.filter((item) => item !== muscle) : [...state.muscles, muscle];
    change({ muscles, focus: "full_body" });
  }

  function swap(index) {
    const workout = state.workout;
    const choice = engine.alternatives({ ...options(), workout, exercise: workout.exercises[index] })[0];
    if (!choice) return render(`Nothing else here fits in place of ${workout.exercises[index].name}.`);
    const before = workout.exercises[index].name;
    state.workout = engine.swap(workout, index, choice);
    render(`Swapped ${before} for ${choice.name}.`);
    lines.querySelectorAll("button")[index].focus({ preventScroll: true });
  }

  function chip(label, pressed, action) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = label;
    button.setAttribute("aria-pressed", pressed);
    button.addEventListener("click", action);
    return button;
  }

  // Rebuilding a row drops keyboard focus, so put it back on the same button.
  function fill(row, buttons) {
    const at = [...row.children].indexOf(document.activeElement);
    row.replaceChildren(...buttons);
    if (at >= 0) row.children[at]?.focus({ preventScroll: true });
  }

  function render(note) {
    const { workout } = state;
    fill(byId("focus"), PRESETS.map(([value, label]) => chip(label, !state.muscles.length && state.focus === value,
      () => change({ focus: value, muscles: [] }))));
    fill(byId("setup"), SETUP.map(([key, value, label]) => chip(label, state[key] === value, () => change({ [key]: value }))));
    byId("title").textContent = workout.title;
    byId("meta").textContent = `${workout.exercises.length} exercises, about ${workout.estimatedMinutes} min`;
    lines.replaceChildren(...workout.exercises.map((exercise, index) => {
      const item = document.createElement("li"), button = document.createElement("button");
      const name = document.createElement("b"), dose = document.createElement("span");
      button.type = "button";
      name.textContent = exercise.name;
      dose.textContent = `${exercise.sets} × ${exercise.reps.replace("-", "–")}`;
      button.append(name, dose);
      button.addEventListener("click", () => swap(index));
      for (const type of ["pointerenter", "focus"]) button.addEventListener(type, () => light(exercise.primary_muscle));
      for (const type of ["pointerleave", "blur"]) button.addEventListener(type, () => light());
      item.append(button);
      return item;
    }));
    tip.textContent = note;
    light();
  }

  byId("again").addEventListener("click", () => change({ seed: state.seed + 1 }));

  // A real Code 39 barcode that scans as GRUNTR. 1 marks a wide bar or gap.
  let x = 0;
  for (const code of ["010010100", "000001101", "100000110", "110000001", "000010011", "000010110", "100000110", "010010100"]) {
    [...code].forEach((wide, index) => {
      const width = wide === "1" ? 2.5 : 1;
      if (index % 2 === 0) {
        const bar = document.createElementNS(SVG, "rect");
        for (const [key, value] of Object.entries({ x, y: 0, width, height: 30 })) bar.setAttribute(key, value);
        byId("bars").append(bar);
      }
      x += width;
    });
    x += 1;
  }
  byId("bars").setAttribute("viewBox", `0 0 ${x - 1} 30`);

  build();
}
