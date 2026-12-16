// Port of GRUNTR iOS 1439 SpotterNearbyGymsModel (SpotterTrainingLocation.swift, commit 7aadac8):
// the same searches, brand lists, filters, de-duplication and ordering, run against the
// Apple Maps Server API instead of MapKit.

export type Category = "gym" | "studio" | "climbing" | "training";
type Kind = "commercialGym" | "namedStudio" | "namedClimbing" | "climbing" | "studio" | "training" | "fitnessPOI";

export interface SearchQuery { name: string; matches: string[]; kind: Kind }
export interface ApplePlace {
  name?: string;
  coordinate?: { latitude?: number; longitude?: number };
  poiCategory?: string;
  structuredAddress?: { locality?: string; subLocality?: string; thoroughfare?: string; subThoroughfare?: string; areasOfInterest?: string[] };
  formattedAddressLines?: string[];
}
export interface Place {
  name: string;
  category: Category;
  latitude: number;
  longitude: number;
  distance_m: number;
  locality: string | null;
  neighborhood: string | null;
  street: string | null;
  address: string | null;
}

const gymBrands: [string, string[]][] = [
  ["Fitness SF", ["fitness sf"]], ["Castro Fitness", ["castro fitness"]], ["Alex Fitness", ["alex fitness"]], ["LiveFit", ["livefit", "live fit"]],
  ["Equinox", ["equinox"]], ["24 Hour Fitness", ["24 hour fitness"]], ["Crunch Fitness", ["crunch"]],
  ["Bay Club", ["bay club"]], ["Planet Fitness", ["planet fitness"]], ["LA Fitness", ["la fitness"]],
  ["Gold's Gym", ["gold's gym", "golds gym"]], ["Anytime Fitness", ["anytime fitness"]], ["YMCA", ["ymca"]],
  ["UFC Gym", ["ufc gym"]], ["Life Time", ["life time", "lifetime fitness"]], ["Chuze Fitness", ["chuze"]],
  ["EoS Fitness", ["eos fitness"]], ["In-Shape", ["in-shape", "in shape"]], ["Snap Fitness", ["snap fitness"]],
];
const climbingBrands: [string, string[]][] = [
  ["Touchstone Climbing", ["touchstone", "mission cliffs", "dogpatch boulders", "great western power", "berkeley ironworks"]],
  ["Mission Cliffs", ["mission cliffs"]], ["Dogpatch Boulders", ["dogpatch boulders"]],
  ["Great Western Power Company", ["great western power"]], ["Berkeley Ironworks", ["berkeley ironworks"]],
  ["Bouldering Project", ["bouldering project"]], ["Movement Climbing", ["movement", "planet granite"]],
  ["Mesa Rim", ["mesa rim"]], ["Sender One", ["sender one"]],
];
const studioBrands: [string, string[]][] = [
  ["Barry's", ["barry's", "barrys"]], ["The Bar Method", ["bar method"]], ["SoulCycle", ["soulcycle"]],
  ["Orangetheory Fitness", ["orangetheory"]], ["F45 Training", ["f45"]], ["Solidcore", ["solidcore"]],
  ["Club Pilates", ["club pilates"]], ["CorePower Yoga", ["corepower"]], ["YogaSix", ["yogasix", "yoga six"]],
  ["Pure Barre", ["pure barre"]], ["CycleBar", ["cyclebar"]], ["Rumble Boxing", ["rumble"]],
  ["Title Boxing Club", ["title boxing"]], ["Lagree", ["lagree", "megaformer"]], ["Megaformer", ["megaformer", "lagree"]],
  ["Pvolve", ["pvolve", "p.volve"]], ["BODYBAR Pilates", ["bodybar"]], ["StretchLab", ["stretchlab", "stretch lab"]],
  ["Row House", ["row house"]], ["AKT Fitness", ["akt"]], ["Burn Boot Camp", ["burn boot camp", "burn bootcamp"]],
  ["Shred415", ["shred415", "shred 415"]], ["Basecamp Fitness", ["basecamp fitness"]], ["Hotworx", ["hotworx"]],
  ["Modo Yoga", ["modo yoga"]], ["YogaWorks", ["yogaworks", "yoga works"]], ["Y7 Studio", ["y7 studio"]],
  ["Ritual Hot Yoga", ["ritual hot yoga"]], ["Physique 57", ["physique 57"]],
];
const genericQueries: SearchQuery[] = [
  { name: "climbing gym", matches: [], kind: "climbing" },
  { name: "bouldering gym", matches: [], kind: "climbing" },
  { name: "pilates studio", matches: ["pilates", "lagree"], kind: "studio" },
  { name: "barre studio", matches: ["barre"], kind: "studio" },
  { name: "indoor cycling studio", matches: ["cycle", "cycling", "spin", "ride"], kind: "studio" },
  { name: "boxing fitness studio", matches: ["boxing", "box"], kind: "studio" },
  { name: "hot yoga studio", matches: ["yoga"], kind: "studio" },
  { name: "HIIT studio", matches: ["hiit", "bootcamp", "boot camp"], kind: "studio" },
  { name: "rowing studio", matches: ["row", "rowing"], kind: "studio" },
];
const trainingQueries: SearchQuery[] = [
  { name: "personal training studio", matches: [], kind: "training" },
  { name: "personal training gym", matches: [], kind: "training" },
  { name: "personal trainer", matches: [], kind: "training" },
  { name: "fitness center", matches: [], kind: "training" },
  { name: "gym", matches: [], kind: "fitnessPOI" },
];
const climbingNames = ["climb", "boulder", "cliffs"];
const excludedNames = ["massage", "meditation", "sound", "healing", "reiki", "dance", "folk", "therapy",
  "clinic", "chiropract", "salon", "acupuncture", "nutrition"];
const excludedVenueNames = ["hotel", "ritz", "marriott", "hilton", "hyatt", "westin", "four seasons", "federal",
  "corporate", "building", "residents", "apartment", "soccer", "football", "basketball",
  "tennis", "golf", "swim school", "play", "kids", "trampoline", "party"];
const privateTrainingNames = ["private", "personal training", "coach"];
const trainingNames = ["fitness", "fit", "strong", "strength", "training", "trainer", "conditioning", "performance", "coach", "private"];
const martialArtsNames = ["martial arts", "karate", "taekwondo", "tae kwon do", "jiu jitsu", "jiu-jitsu", "jujitsu",
  "judo", "aikido", "kung fu", "muay thai", "krav maga", "capoeira"];
const neighborhoodNames: Record<string, string> = {
  "soma": "SoMa", "somisspo": "SoMa", "south of market": "SoMa", "yerba buena": "SoMa",
  "ne mission industrial zone": "Mission", "central waterfront": "Dogpatch", "the beacon": "Mission Bay",
};

export const searchRadiusMeters = 8_000;
export const maximumDistanceMeters = 16_000;

/** Every search the iOS app runs, in the same priority order. */
export function searchQueries(): SearchQuery[] {
  const gyms = gymBrands.map(([name, matches]) => ({ name, matches, kind: "commercialGym" as Kind }));
  const climbing = climbingBrands.map(([name, matches]) => ({ name, matches, kind: "namedClimbing" as Kind }));
  const studios = studioBrands.map(([name, matches]) => ({ name, matches, kind: "namedStudio" as Kind }));
  return [...gyms, ...trainingQueries, ...climbing, ...studios.slice(0, 3), ...genericQueries, ...studios.slice(3)];
}

function part(value?: string | null) {
  const trimmed = String(value ?? "").trim();
  return trimmed || null;
}

/** Mirrors SpotterNearbyGymsModel.place(_:for:). Returns null for results iOS would drop. */
/** Searches that iOS limits to MapKit's fitness-center category. */
export function usesFitnessFilter(query: SearchQuery) {
  return query.kind === "training" || query.kind === "fitnessPOI";
}

export function classify(item: ApplePlace, query: SearchQuery): Omit<Place, "distance_m"> | null {
  const name = part(item.name);
  const latitude = Number(item.coordinate?.latitude);
  const longitude = Number(item.coordinate?.longitude);
  if (!name || !Number.isFinite(latitude) || !Number.isFinite(longitude)) return null;
  const key = name.toLowerCase().replaceAll("’", "'");
  const words = key.split(/[^\p{L}\p{N}]+/u).filter(Boolean);
  const hasAny = (fragments: string[]) => fragments.some((fragment) => key.includes(fragment));
  const matchesBrand = (fragments: string[]) => fragments.some((term) => {
    const wholeWord = term.length <= 3 || term === "crunch" || term === "rumble";
    return wholeWord ? words.includes(term) : key.includes(term);
  });
  // Results from a FitnessCenter-filtered search are fitness centers even if Apple omits poiCategory.
  const isFitnessCenter = item.poiCategory === "FitnessCenter" || (!item.poiCategory && usesFitnessFilter(query));
  const isClimbingCategory = item.poiCategory === "RockClimbing";
  const isClimbing = isClimbingCategory || hasAny(climbingNames);
  const hasExcludedName = hasAny(excludedNames) || words.includes("spa") ||
    (!key.includes("boxing") && (hasAny(martialArtsNames) || words.includes("mma")));
  const isPrivateTraining = hasAny(privateTrainingNames) || words.includes("pt");
  const isGymBrand = gymBrands.some(([, matches]) => matchesBrand(matches));
  const studioBrand = studioBrands.find(([, matches]) => matchesBrand(matches));
  if (hasAny(excludedVenueNames)) return null;
  if (key.includes("fitness center") && !isGymBrand && !studioBrand) return null;

  let category: Category;
  if (isGymBrand) category = "gym";
  else if (studioBrand) category = "studio";
  else {
    switch (query.kind) {
      case "commercialGym":
      case "namedStudio":
        return null;
      case "namedClimbing":
        if (hasExcludedName || !(isClimbing || (matchesBrand(query.matches) &&
          (query.name !== "Movement Climbing" || isFitnessCenter || key.includes("planet granite"))))) return null;
        category = "climbing";
        break;
      case "climbing":
        if (!isClimbing || hasExcludedName || isPrivateTraining) return null;
        category = "climbing";
        break;
      default:
        if (hasExcludedName || !(isFitnessCenter || isClimbingCategory)) return null;
        if (isClimbing) category = "climbing";
        else if (!isPrivateTraining && genericQueries.some((studio) => matchesBrand(studio.matches))) category = "studio";
        else if (isFitnessCenter && (hasAny(trainingNames) || words.includes("pt"))) category = "training";
        else return null;
    }
  }
  const address = item.structuredAddress ?? {};
  const neighborhood = part(address.subLocality);
  const street = part(address.thoroughfare);
  return {
    name, category, latitude, longitude,
    locality: part(address.locality),
    neighborhood: neighborhood ? neighborhoodNames[neighborhood.toLowerCase()] ?? neighborhood : null,
    street,
    address: street ? [part(address.subThoroughfare), street].filter(Boolean).join(" ")
      : part(address.areasOfInterest?.[0]) ?? null,
  };
}

export function distanceMeters(a: number, b: number, c: number, d: number) {
  const rad = Math.PI / 180;
  const x = (c - a) * rad;
  const y = (d - b) * rad;
  const h = Math.sin(x / 2) ** 2 + Math.cos(a * rad) * Math.cos(c * rad) * Math.sin(y / 2) ** 2;
  return 6_371_000 * 2 * Math.asin(Math.min(1, Math.sqrt(h)));
}

/** Mirrors SpotterNearbyGymsModel.sorted(_:near:): distance cap, de-duplication, gyms first. */
export function sortPlaces(places: Omit<Place, "distance_m">[], latitude: number, longitude: number): Place[] {
  const nearby = places
    .map((place) => ({ ...place, distance_m: distanceMeters(latitude, longitude, place.latitude, place.longitude) }))
    .filter((place) => Number.isFinite(place.distance_m) && place.distance_m <= maximumDistanceMeters)
    .sort((a, b) => a.distance_m - b.distance_m);
  const distinct: Place[] = [];
  for (const category of ["gym", "climbing", "studio", "training"] as Category[]) {
    for (const place of nearby) {
      if (place.category !== category) continue;
      const duplicate = distinct.some((candidate) => {
        const separation = distanceMeters(candidate.latitude, candidate.longitude, place.latitude, place.longitude);
        if (separation <= 300 && candidate.name.toLowerCase() === place.name.toLowerCase()) return true;
        return category === "training" && candidate.category !== "training" && separation <= 60;
      });
      if (!duplicate) distinct.push(place);
    }
  }
  return distinct.sort((a, b) => {
    if ((a.category === "gym") !== (b.category === "gym")) return a.category === "gym" ? -1 : 1;
    return a.distance_m === b.distance_m ? a.name.localeCompare(b.name) : a.distance_m - b.distance_m;
  });
}

/** Bounding box (north,east,south,west) for a radius around a point, for the searchRegion parameter. */
export function searchRegion(latitude: number, longitude: number, radiusMeters = searchRadiusMeters) {
  const dLat = radiusMeters / 111_320;
  const dLon = radiusMeters / (111_320 * Math.max(0.01, Math.cos(latitude * Math.PI / 180)));
  const f = (n: number) => n.toFixed(5);
  return `${f(latitude + dLat)},${f(longitude + dLon)},${f(latitude - dLat)},${f(longitude - dLon)}`;
}
