import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://benjaminbenz.com",
  "https://www.benjaminbenz.com",
  "https://gruntr.app",
  "http://127.0.0.1:4177",
  "http://localhost:4177",
  "http://127.0.0.1:4191",
  "http://localhost:4191",
  "http://127.0.0.1:4196",
  "http://localhost:4196",
  "http://127.0.0.1:4220",
  "http://localhost:4220"
]);

function corsHeaders(request: Request) {
  const origin = request.headers.get("Origin") || "https://benjaminbenz.com";
  const allowedOrigin = allowedOrigins.has(origin) ? origin : "https://benjaminbenz.com";

  return {
    "Access-Control-Allow-Origin": allowedOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
}

function jsonResponse(request: Request, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders(request),
      "Content-Type": "application/json",
      "Cache-Control": "no-store"
    }
  });
}

function stringValue(value: unknown) {
  return typeof value === "string" ? value.trim() : "";
}

function nutrientAmount(food: Record<string, unknown>, names: string[]) {
  const nutrients = Array.isArray(food.foodNutrients) ? food.foodNutrients : [];

  for (const nutrient of nutrients) {
    if (!nutrient || typeof nutrient !== "object") {
      continue;
    }

    const source = nutrient as Record<string, unknown>;
    const nutrientName = String(source.nutrientName || source.name || "").toLowerCase();
    const match = names.some((name) => nutrientName === name || nutrientName.includes(name));

    if (!match) {
      continue;
    }

    const value = Number(source.value ?? source.amount);

    if (Number.isFinite(value)) {
      return Math.round(value * 10) / 10;
    }
  }

  return null;
}

function servingLabel(food: Record<string, unknown>) {
  const household = stringValue(food.householdServingFullText);

  if (household) {
    return household;
  }

  const size = Number(food.servingSize);
  const unit = stringValue(food.servingSizeUnit);

  if (Number.isFinite(size) && unit) {
    return `${size}${unit}`;
  }

  return "100g";
}

serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders(request) });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Use POST." }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const authHeader = request.headers.get("Authorization") || "";

  if (!supabaseUrl || !anonKey) {
    return jsonResponse(request, { error: "Food lookup is missing Supabase secrets." }, 500);
  }

  if (!authHeader.startsWith("Bearer ")) {
    return jsonResponse(request, { error: "Sign in first." }, 401);
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false },
    global: { headers: { Authorization: authHeader } }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();

  if (userError || !userData.user?.email) {
    return jsonResponse(request, { error: "Could not verify login." }, 401);
  }

  const body = await request.json().catch(() => ({}));
  const safeBody = body && typeof body === "object" ? body as Record<string, unknown> : {};
  const query = stringValue(safeBody.query);

  if (query.length < 2) {
    return jsonResponse(request, { foods: [] });
  }

  const libraryNeedle = query.toLowerCase().replace(/[^a-z0-9\s-]/g, " ").replace(/\s+/g, " ").trim().slice(0, 80);
  let libraryFoods: Record<string, unknown>[] = [];

  if (libraryNeedle) {
    const { data: libraryRows } = await userClient
      .from("shared_food_library")
      .select("id,food_name,brand,serving,calories,protein,carbs,fat,created_at")
      .or(`food_name.ilike.%${libraryNeedle}%,brand.ilike.%${libraryNeedle}%`)
      .order("created_at", { ascending: false })
      .limit(8);

    libraryFoods = (libraryRows || []).map((row) => ({
      libraryId: String(row.id || ""),
      description: stringValue(row.food_name),
      brandOwner: stringValue(row.brand),
      serving: stringValue(row.serving),
      calories: Number(row.calories),
      protein: Number(row.protein),
      carbs: Number(row.carbs),
      fat: Number(row.fat),
      source: "Shared food label"
    }));
  }

  const apiKey = Deno.env.get("USDA_FDC_API_KEY") || "DEMO_KEY";
  const response = await fetch(`https://api.nal.usda.gov/fdc/v1/foods/search?api_key=${encodeURIComponent(apiKey)}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      query,
      pageSize: 8,
      dataType: ["Foundation", "SR Legacy", "Survey (FNDDS)", "Branded"]
    })
  });

  if (!response.ok && !libraryFoods.length) {
    return jsonResponse(request, { error: "Food lookup is not available right now." }, 502);
  }

  const payload = response.ok ? await response.json().catch(() => ({})) : {};
  const foods = Array.isArray(payload.foods) ? payload.foods : [];

  return jsonResponse(request, {
    foods: [
      ...libraryFoods,
      ...foods.map((food) => {
      const source = food && typeof food === "object" ? food as Record<string, unknown> : {};

      return {
        fdcId: String(source.fdcId || ""),
        description: stringValue(source.description),
        brandOwner: stringValue(source.brandOwner),
        serving: servingLabel(source),
        calories: nutrientAmount(source, ["energy"]),
        protein: nutrientAmount(source, ["protein"]),
        carbs: nutrientAmount(source, ["carbohydrate"]),
        fat: nutrientAmount(source, ["total lipid", "fat"]),
        source: "USDA FoodData Central"
      };
    }).filter((food) => food.description)
    ].slice(0, 8)
  });
});
