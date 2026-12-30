import { handle } from "./handler.ts";
import { generateKeyPair, exportPKCS8, jwtVerify } from "npm:jose@6.1.3";

function check(test: unknown) {
  if (!test) throw new Error("Unexpected push behavior");
}
const url = "https://fixture.invalid";
const { privateKey, publicKey } = await generateKeyPair("ES256", { extractable: true });
const secrets: Record<string, string> = {
  SUPABASE_URL: url, SUPABASE_SERVICE_ROLE_KEY: "fixture",
  APNS_KEY_ID: "TEST123456", APNS_PRIVATE_KEY: await exportPKCS8(privateKey),
};
const env = (name: string) => secrets[name];
const request = () => new Request(url, {
  method: "POST", body: JSON.stringify({ticket: crypto.randomUUID(), token: "ignored"}),
});

Deno.test("invalid ticket and missing signing credentials fail closed", async () => {
  const noNetwork = () => { throw Error("No external requests expected"); };
  check((await handle(new Request(url), () => undefined, noNetwork)).status === 503);
  check((await handle(new Request(url, { method: "POST" }), env, noNetwork)).status === 400);
  check((await handle(new Request(url), env, noNetwork)).status === 204);
});

Deno.test("replayed, quiet or revoked ticket cannot send a push", async () => {
  let calls = 0;
  const result = await handle(request(), env, async input => {
    calls++;
    check(String(input).endsWith("sc_claim_push"));
    return Response.json([]);
  });
  check(result.status === 204 && calls === 1);
});

for (const event of ["started", "ended"]) {
  Deno.test("signed passive alert for " + event + " with no offline queue", async () => {
    let calls = 0;
    const token = "ab".repeat(32);
    const result = await handle(request(), env, async (input, init) => {
      calls++;
      if (String(input).endsWith("sc_claim_push")) return Response.json([{ token, event, registration: "id" }]);
      check(String(input) === "https://api.sandbox.push.apple.com/3/device/" + token);
      const headers = new Headers(init?.headers);
      check(headers.get("apns-expiration") === "0" && headers.get("apns-push-type") === "alert");
      check(headers.get("apns-topic") === "com.BabySleepTracker");
      const jwt = headers.get("authorization")!.slice(7);
      const verified = await jwtVerify(jwt, publicKey, { issuer: "2GF6Y44N8Z", algorithms: ["ES256"] });
      check(verified.protectedHeader.kid === secrets.APNS_KEY_ID);
      const body = JSON.parse(String(init?.body));
      check(body.caregiver && !body.aps.sound && !body.aps.badge && body.aps["interruption-level"] === "passive");
      check(body.aps.alert.body.includes(event === "started" ? "started" : "finished"));
      return new Response(null, { status: 200 });
    });
    check(result.status === 204 && calls === 2);
  });
}

Deno.test("unregistered token retires only that registration", async () => {
  let retired = false;
  const result = await handle(request(), env, async (input, init) => {
    if (String(input).endsWith("sc_claim_push")) return Response.json([{ token: "aa".repeat(32), event: "ended", registration: "old" }]);
    if (String(input).endsWith("sc_retire_push")) {
      retired = JSON.parse(String(init?.body)).p_registration === "old";
      return new Response(null, {status:204});
    }
    return Response.json({reason: "Unregistered"}, {status:410});
  });
  check(result.status === 502 && retired);
});
