// Supabase Edge Function: activate-license (Deno / TypeScript)
// Keeps the Ed25519 private signing key strictly server-side in Supabase Secrets.
//
// Required secrets (Supabase Dashboard -> Edge Functions -> Secrets):
//   ED25519_PRIVATE_KEY_B64  (raw 32-byte Ed25519 seed, base64)
// Auto-provided by Supabase:
//   SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY

import { createClient } from "jsr:@supabase/supabase-js@2";

const MAX_TRANSFERS_PER_30_DAYS = 2;
const PKCS8_ED25519_PREFIX = new Uint8Array([
  0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06,
  0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
]);

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function b64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64.trim());
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function bytesToB64(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

async function sha256Hex(text: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function normalizeSeedToPkcs8(rawSecret: string): Uint8Array {
  const cleaned = rawSecret
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/[\s"']/g, "")
    .replace(/-/g, "+")
    .replace(/_/g, "/");
  const bytes = b64ToBytes(cleaned);
  if (bytes.length === 48) return bytes;
  const seed = bytes.length === 64 ? bytes.subarray(0, 32) : bytes;
  if (seed.length !== 32) {
    throw new Error(`ED25519_PRIVATE_KEY_B64 must be 32, 48, or 64 bytes (got ${bytes.length})`);
  }
  const pkcs8 = new Uint8Array(PKCS8_ED25519_PREFIX.length + 32);
  pkcs8.set(PKCS8_ED25519_PREFIX, 0);
  pkcs8.set(seed, PKCS8_ED25519_PREFIX.length);
  return pkcs8;
}

async function signCanonicalPayload(payload: Record<string, unknown>, seedB64: string): Promise<string> {
  const pkcs8 = normalizeSeedToPkcs8(seedB64);
  const key = await crypto.subtle.importKey("pkcs8", pkcs8, { name: "Ed25519" }, false, ["sign"]);
  // Exact field order matching Dart's LicensePayload.toCanonicalJson()
  const canonical = JSON.stringify({
    v: payload.v,
    license_key: payload.license_key,
    email: payload.email,
    plan: payload.plan,
    device_id: payload.device_id,
    issued_at: payload.issued_at,
    expires_at: payload.expires_at,
  });
  const sig = await crypto.subtle.sign("Ed25519", key, new TextEncoder().encode(canonical));
  return bytesToB64(new Uint8Array(sig));
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const privSeedB64 = Deno.env.get("ED25519_PRIVATE_KEY_B64");
  if (!privSeedB64) return json({ error: "Server signing key not configured" }, 500);

  const body = await req.json().catch(() => ({}));
  const action = String(body.action ?? "activate");
  if (action !== "activate" && action !== "transfer" && action !== "activate_key") {
    return json({ error: "Invalid action" }, 400);
  }

  const licenseKey = String(body.license_key ?? "").trim().toUpperCase();
  const activationKey = String(body.activation_key ?? "").trim().toUpperCase();
  const deviceId = String(body.device_id ?? "").trim();
  const platform = String(body.platform ?? "android").trim().toLowerCase();
  const deviceLabel = String(body.device_label ?? "").trim();
  const oldDeviceId = String(body.old_device_id ?? "").trim();

  if (!licenseKey || !deviceId) return json({ error: "license_key and device_id required" }, 400);
  if (action === "activate_key" && !activationKey) {
    return json({ error: "activation_key required" }, 400);
  }
  if (!["linux", "windows", "android"].includes(platform)) {
    return json({ error: "Invalid platform" }, 400);
  }

  let callerEmail = "";
  if (action !== "activate_key") {
    const authHeader = req.headers.get("Authorization") ?? "";
    if (!authHeader.startsWith("Bearer ")) return json({ error: "Missing auth token" }, 401);
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userRes, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userRes.user?.email) {
      return json({ error: "Invalid or expired email verification session" }, 401);
    }
    callerEmail = userRes.user.email.toLowerCase();
  }

  const admin = createClient(supabaseUrl, serviceKey);
  const { data: lic, error: licErr } = await admin
    .from("licenses")
    .select("*")
    .eq("license_key", licenseKey)
    .maybeSingle();

  if (licErr) return json({ error: "Failed to load license" }, 500);
  if (!lic) {
    return action === "activate_key"
      ? json({ error: "Invalid serial or activation key." }, 403)
      : json({ error: "License key not found" }, 404);
  }

  if (action === "activate_key") {
    // shortcut: relies on high-entropy keys (no DB rate limit table yet); add per-IP throttling if abused.
    const expectedHash = String(lic.activation_key_hash ?? "").trim().toLowerCase();
    const gotHash = await sha256Hex(activationKey);
    if (!expectedHash || !timingSafeEqualHex(expectedHash, gotHash)) {
      return json({ error: "Invalid serial or activation key." }, 403);
    }
    callerEmail = String(lic.owner_email ?? "").toLowerCase();
  }

  if (lic.status !== "active") return json({ error: `License is ${lic.status}` }, 403);
  if (lic.expires_at && new Date(lic.expires_at).getTime() < Date.now()) {
    return json({ error: "License has expired" }, 403);
  }
  if (lic.plan === "desktop_only" && platform === "android") {
    return json({ error: "Desktop Only license cannot be activated on Android." }, 403);
  }
  if (lic.plan === "mobile_only" && platform !== "android") {
    return json({ error: "Mobile Only license cannot be activated on desktop." }, 403);
  }

  // Atomically claim owner_email on first Email OTP activation to prevent concurrent overwrite.
  if (action !== "activate_key") {
    if (!lic.owner_email) {
      const { data: claimed, error: claimErr } = await admin
        .from("licenses")
        .update({ owner_email: callerEmail, updated_at: new Date().toISOString() })
        .eq("id", lic.id)
        .is("owner_email", null)
        .select("owner_email")
        .maybeSingle();
      if (claimErr) return json({ error: "Failed to claim license" }, 500);
      if (!claimed) {
        const { data: reloaded, error: reloadErr } = await admin
          .from("licenses")
          .select("owner_email")
          .eq("id", lic.id)
          .maybeSingle();
        if (reloadErr) return json({ error: "Failed to verify license owner" }, 500);
        if (String(reloaded?.owner_email ?? "").toLowerCase() !== callerEmail) {
          return json({ error: "This license key is registered to another email." }, 403);
        }
      }
    } else if (String(lic.owner_email).toLowerCase() !== callerEmail) {
      return json({ error: "This license key is registered to another email." }, 403);
    }
  }

  const { data: devices, error: devErr } = await admin
    .from("license_devices")
    .select("device_id, platform, device_label, last_activated_at")
    .eq("license_id", lic.id);
  if (devErr) return json({ error: "Failed to load registered devices" }, 500);
  const existing = devices ?? [];
  const alreadyBound = existing.some((d) => d.device_id === deviceId);

  // Sign before mutating license_devices so a signing/secret error never leaves a half-bound device.
  const payload = {
    v: 1,
    license_key: lic.license_key,
    email: callerEmail,
    plan: lic.plan,
    device_id: deviceId,
    issued_at: new Date().toISOString(),
    expires_at: lic.expires_at ?? null,
  };
  let sig: string;
  try {
    sig = await signCanonicalPayload(payload, privSeedB64);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return json({ error: `Signing failed: ${msg}` }, 500);
  }

  if (action === "transfer") {
    if (!oldDeviceId) return json({ error: "old_device_id required for transfer" }, 400);
    if (oldDeviceId === deviceId) {
      return json({ error: "New device must differ from old device." }, 400);
    }
    if (!existing.some((d) => d.device_id === oldDeviceId)) {
      return json({ error: "Old device is not registered on this license" }, 404);
    }
    const since = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString();
    const { count, error: countErr } = await admin
      .from("license_transfers")
      .select("id", { count: "exact", head: true })
      .eq("license_id", lic.id)
      .gte("transferred_at", since);
    if (countErr) return json({ error: "Failed to check transfer quota" }, 500);
    if ((count ?? 0) >= MAX_TRANSFERS_PER_30_DAYS) {
      return json({ error: "Transfer limit reached (max 2 transfers per 30 days). Contact support." }, 429);
    }
    const { error: delErr } = await admin
      .from("license_devices")
      .delete()
      .eq("license_id", lic.id)
      .eq("device_id", oldDeviceId);
    if (delErr) return json({ error: "Failed to remove old device" }, 500);
    const { error: upsertErr } = await admin.from("license_devices").upsert(
      { license_id: lic.id, device_id: deviceId, platform, device_label: deviceLabel, last_activated_at: new Date().toISOString() },
      { onConflict: "license_id,device_id" },
    );
    if (upsertErr) return json({ error: "Failed to register new device" }, 500);
    const { error: logErr } = await admin.from("license_transfers").insert({
      license_id: lic.id,
      old_device_id: oldDeviceId,
      new_device_id: deviceId,
    });
    if (logErr) return json({ error: "Failed to record transfer" }, 500);
  } else if (alreadyBound) {
    const { error: updErr } = await admin
      .from("license_devices")
      .update({ platform, device_label: deviceLabel, last_activated_at: new Date().toISOString() })
      .eq("license_id", lic.id)
      .eq("device_id", deviceId);
    if (updErr) return json({ error: "Failed to update device record" }, 500);
  } else if (existing.length < lic.max_devices) {
    const { error: insErr } = await admin.from("license_devices").insert({
      license_id: lic.id,
      device_id: deviceId,
      platform,
      device_label: deviceLabel,
    });
    if (insErr) return json({ error: "Failed to register device" }, 500);
    // shortcut: post-insert recount guards concurrent overflow; move to a Postgres RPC if contention grows.
    const { count: afterCount, error: afterErr } = await admin
      .from("license_devices")
      .select("id", { count: "exact", head: true })
      .eq("license_id", lic.id);
    if (afterErr) return json({ error: "Failed to verify device count" }, 500);
    if ((afterCount ?? 0) > lic.max_devices) {
      await admin.from("license_devices").delete().eq("license_id", lic.id).eq("device_id", deviceId);
      return action === "activate_key"
        ? json({ error: "This license is permanently allocated to another device." }, 409)
        : json(
          {
            error: `License is already active on ${lic.max_devices}/${lic.max_devices} device(s).`,
            devices: existing,
          },
          409,
        );
    }
  } else {
    return action === "activate_key"
      ? json({ error: "This license is permanently allocated to another device." }, 409)
      : json(
        {
          error: `License is already active on ${existing.length}/${lic.max_devices} device(s).`,
          devices: existing,
        },
        409,
      );
  }

  const companyProfile =
    lic.company_profile && typeof lic.company_profile === "object"
      ? lic.company_profile
      : null;
  return json({ payload, sig, company_profile: companyProfile });
});
