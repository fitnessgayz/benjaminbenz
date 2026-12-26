export async function verifySignupTurnstile(fetcher, secret, token) {
  if (!secret || typeof token !== "string" || !token || token.length > 2048) return false;
  try {
    const response = await fetcher("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ secret, response: token }),
      signal: AbortSignal.timeout(5000)
    });
    if (!response.ok) return false;
    const result = await response.json();
    return result.success === true && result.action === "signup" &&
      (result.hostname === "gruntr.app" || result.hostname === "www.gruntr.app");
  } catch { return false; }
}
