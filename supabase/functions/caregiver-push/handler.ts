import { importPKCS8, SignJWT } from "npm:jose@6.1.3";

type Env = (name: string) => string | undefined;
type Send = typeof fetch;
const topic = "com.BabySleepTracker";
const team = "2GF6Y44N8Z";
let cache: { id: string; jwt: string; issued: number } | undefined;

async function provider(env: Env) {
  const id = env("APNS_KEY_ID")?.trim();
  const pem = env("APNS_PRIVATE_KEY")?.trim().replaceAll("\\n", "\n");
  if (!id || !/^[A-Z0-9]{10}$/.test(id) || !pem) throw Error("configuration");
  const issued = Math.floor(Date.now() / 1000);
  if (cache?.id === id && issued - cache.issued < 2400) return cache.jwt;
  const key = await importPKCS8(pem, "ES256");
  const jwt = await new SignJWT({}).setProtectedHeader({ alg: "ES256", kid: id })
    .setIssuer(team).setIssuedAt(issued).sign(key);
  cache = { id, jwt, issued };
  return jwt;
}

// The random, single-use ticket is the webhook credential. The caller cannot supply
// a recipient, topic, event, URL or message. Only the service role can consume a ticket.
export async function handle(req: Request, env: Env = (name) => Deno.env.get(name), send: Send = fetch) {
  const reply = (status: number) => new Response(null, { status, headers: { "cache-control": "no-store" } });
  try {
    if (req.method === "GET") {
      await provider(env);
      return reply(204);
    }
    if (req.method !== "POST") return reply(405);
    if (Number(req.headers.get("content-length")) > 256) return reply(413);
    const body = await req.json().catch(() => null);
    if (typeof body?.ticket !== "string" || !/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(body.ticket)) return reply(400);
    const key = env("SUPABASE_SERVICE_ROLE_KEY");
    const url = env("SUPABASE_URL");
    if (!key || !url) return reply(503);
    async function rpc(name: string, params: Record<string, string>) {
      const result = await send(url + "/rest/v1/rpc/" + name, {
        method: "POST", redirect: "error", signal: AbortSignal.timeout(3500),
        headers: { apikey: key!, Authorization: "Bearer " + key, "Content-Type": "application/json" },
        body: JSON.stringify(params),
      });
      if (!result.ok) throw Error("database");
      return result;
    }
    const jwt = await provider(env);
    const rows = await (await rpc("sc_claim_push", { p_ticket: body.ticket })).json();
    if (rows.length !== 1) return reply(204);
    const { registration, token, event } = rows[0];
    if (!/^[a-f0-9]{32,512}$/.test(token) || !["started", "ended"].includes(event)) return reply(422);
    const response = await send("https://api.sandbox.push.apple.com/3/device/" + token, {
      method: "POST", redirect: "error", signal: AbortSignal.timeout(4500),
      headers: {
        authorization: "bearer " + jwt, "apns-topic": topic, "apns-push-type": "alert",
        "apns-priority": "10", "apns-expiration": "0", "apns-collapse-id": "familyDevUpdate",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        aps: { alert: { title: "Caregiver Update", body: event === "started"
          ? "A caregiver started a sleep log." : "A caregiver finished a sleep log." },
          "interruption-level": "passive" },
        caregiver: true,
      }),
    });
    if (response.ok) return reply(204);
    const reason = (await response.json().catch(() => ({}))).reason;
    if (response.status === 410 || reason === "BadDeviceToken") {
      await rpc("sc_retire_push", { p_registration: registration });
    }
    console.error("APNs delivery rejected", response.status);
    return reply(502);
  } catch {
    return reply(503);
  }
}
