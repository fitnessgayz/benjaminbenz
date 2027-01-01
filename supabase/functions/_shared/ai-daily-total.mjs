// One daily total for AI calls across all members together, on top of each member's own
// limit, so many fake accounts can't add up to a large bill. Photo and Story checks are
// not counted, so uploads are never blocked by it.
export const AI_TOTAL_FEATURE = "ai_all_members";
export const AI_TOTAL_MESSAGE = "GRUNTR's AI features have reached today's limit. Try again tomorrow.";
const DEFAULT_TOTAL = 200;

export function aiDailyTotal(setting) {
  const parsed = Number(setting);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : DEFAULT_TOTAL;
}

/**
 * Counts one AI call against today's total (UTC day). Returns true when the call may go ahead.
 * If the counter itself can't be reached, the call goes ahead (each member's own limit still
 * applies) and the error is logged.
 */
export async function takeAIDailyTotal(service, env, fetcher = fetch) {
  const limit = aiDailyTotal(env.get("GRUNTR_AI_DAILY_TOTAL"));
  try {
    const { data, error } = await service.rpc("consume_daily_allowance", {
      p_feature: AI_TOTAL_FEATURE, p_subject: "all", p_daily_limit: limit,
    });
    if (error) {
      console.error("ai daily total unavailable");
      return true;
    }
    if (data === true) return true;
  } catch {
    console.error("ai daily total unavailable");
    return true;
  }
  console.warn(JSON.stringify({ event: "ai_daily_total_reached", limit }));
  await alertOnce(service, env, fetcher, limit);
  return false;
}

// Emails the owner the first time the total is reached each day. Without a Resend key,
// sender and owner address it only logs.
async function alertOnce(service, env, fetcher, limit) {
  try {
    const { data: first } = await service.rpc("consume_daily_allowance", {
      p_feature: "ai_all_members_alert", p_subject: "all", p_daily_limit: 1,
    });
    if (first !== true) return;
    const key = env.get("RESEND_API_KEY");
    // Same sender and owner addresses the contact form already uses, unless alert ones are set.
    const from = env.get("GRUNTR_ALERT_FROM") || env.get("CONTACT_MESSAGE_FROM") || env.get("PASSWORD_NOTIFICATION_FROM");
    const to = (env.get("GRUNTR_ALERT_EMAILS") || env.get("COACH_ADMIN_EMAILS") || "")
      .split(",").map((item) => item.trim()).filter(Boolean);
    if (!key || !from || !to.length) return;
    await fetcher("https://api.resend.com/emails", {
      method: "POST", signal: AbortSignal.timeout(5000),
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        from, to,
        subject: "GRUNTR AI reached today's limit",
        text: `GRUNTR's AI features reached today's total of ${limit} requests for all members together. ` +
          "Members see \"try again tomorrow\" until midnight UTC. Photo and Story checks keep working. " +
          "If this is real use and not abuse, raise GRUNTR_AI_DAILY_TOTAL in Supabase.",
      }),
    });
  } catch {
    console.error("ai daily total alert failed");
  }
}
