// @ts-nocheck -- Deno Edge Function (types resolved by Deno / Supabase runtime, not Node TS).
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

function generateRenewalSecretHex(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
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
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pkcs8.slice().buffer,
    { name: "Ed25519" },
    false,
    ["sign"],
  );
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

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const privSeedB64 = Deno.env.get("ED25519_PRIVATE_KEY_B64");
  if (!privSeedB64) return json({ error: "Server signing key not configured" }, 500);

  const body = await req.json().catch(() => ({}));
  const action = String(body.action ?? "activate");
  if (
    action !== "activate" &&
    action !== "transfer" &&
    action !== "activate_key" &&
    action !== "allocate_series"
  ) {
    return json({ error: "Invalid action" }, 400);
  }

  const licenseKey = String(body.license_key ?? "").trim().toUpperCase();
  const activationKey = String(body.activation_key ?? "").trim().toUpperCase();
  const deviceId = String(body.device_id ?? "").trim();
  const platform = String(body.platform ?? "android").trim().toLowerCase();
  const deviceLabel = String(body.device_label ?? "").trim();
  const oldDeviceId = String(body.old_device_id ?? "").trim();
  const excludeSeries = String(body.exclude_series ?? "").trim().toUpperCase();
  const clientRenewalSecret = String(body.renewal_secret ?? "").trim();

  if (!licenseKey || !deviceId) return json({ error: "license_key and device_id required" }, 400);
  if (action === "activate_key" && !activationKey) {
    return json({ error: "activation_key required" }, 400);
  }
  if (!["linux", "windows", "android"].includes(platform)) {
    return json({ error: "Invalid platform" }, 400);
  }

  let callerEmail = "";
  if (action !== "activate_key" && !(action === "allocate_series" && activationKey)) {
    const authHeader = req.headers.get("Authorization") ?? "";
    if (!authHeader.startsWith("Bearer ")) return json({ error: "Missing auth token" }, 401);
    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userRes, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userRes.user?.email) {
      return json({ error: "Invalid or expired email verification session" }, 401);
    }
    if (!userRes.user.email_confirmed_at) {
      return json({ error: "Email address not confirmed." }, 403);
    }
    callerEmail = userRes.user.email.toLowerCase();
  }

  const admin = createClient(supabaseUrl, serviceKey);

  // Atomic DB-backed rate limiting by IP and serial (no permanent lockouts).
  const clientIp =
    (req.headers.get("cf-connecting-ip") ??
      req.headers.get("x-forwarded-for")?.split(",")[0] ??
      "unknown").trim();
  for (const [bucket, maxAttempts] of [
    [`ip:${clientIp}`, 20],
    [`serial:${licenseKey}`, 10],
  ] as const) {
    const { data: retryAfter, error: rlErr } = await admin.rpc(
      "consume_license_rate_limit",
      { p_bucket: bucket, p_max_attempts: maxAttempts, p_window_seconds: 900 },
    );
    if (rlErr) return json({ error: "Rate limit check failed" }, 500);
    if (typeof retryAfter === "number" && retryAfter > 0) {
      return new Response(
        JSON.stringify({
          error: `Too many attempts. Try again in ${retryAfter} seconds.`,
          retry_after_seconds: retryAfter,
        }),
        {
          status: 429,
          headers: {
            "Content-Type": "application/json",
            "Retry-After": String(retryAfter),
          },
        },
      );
    }
  }

  const { data: lic, error: licErr } = await admin
    .from("licenses")
    .select("*")
    .eq("license_key", licenseKey)
    .maybeSingle();

  if (licErr) return json({ error: "Failed to load license" }, 500);
  if (!lic) {
    // Uniform 403 prevents serial-key enumeration across all actions.
    return (action === "activate_key" || action === "allocate_series")
      ? json({ error: "Invalid serial or activation key." }, 403)
      : json({ error: "Invalid license key or credentials." }, 403);
  }

  if (action === "activate_key" || (action === "allocate_series" && activationKey)) {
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

  if (action === "allocate_series") {
    const { data: usedRows, error: usedErr } = await admin
      .from("device_series")
      .select("device_id, series_code")
      .eq("license_id", lic.id);
    if (usedErr) return json({ error: "Failed to load device series" }, 500);
    const rows = (usedRows ?? []) as Array<{ device_id: string; series_code: string }>;
    const existingRow = rows.find((r) => r.device_id === deviceId);
    if (existingRow && existingRow.series_code !== excludeSeries) {
      return json({ series_code: existingRow.series_code });
    }
    const used = new Set(rows.map((r) => String(r.series_code).toUpperCase()));
    if (excludeSeries) used.add(excludeSeries);
    const candidates: string[] = [];
    for (let c = 65; c <= 90; c++) candidates.push(String.fromCharCode(c));
    for (let c = 65; c <= 90; c++) {
      for (let d = 1; d <= 9; d++) candidates.push(`${String.fromCharCode(c)}${d}`);
    }
    const nextCode = candidates.find((code) => !used.has(code));
    if (!nextCode) return json({ error: "No unused series codes left" }, 409);
    const { error: upErr } = await admin
      .from("device_series")
      .upsert(
        { license_id: lic.id, device_id: deviceId, series_code: nextCode },
        { onConflict: "license_id,device_id" },
      );
    if (upErr) return json({ error: "Failed to allocate series code" }, 500);
    return json({ series_code: nextCode });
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
  const existing = (devices ?? []) as Array<{ device_id: string }>;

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

  let nextRenewalSecret: string | null = null;
  if (action === "transfer") {
    if (!oldDeviceId) return json({ error: "old_device_id required for transfer" }, 400);
    if (oldDeviceId === deviceId) {
      return json({ error: "New device must differ from old device." }, 400);
    }
    const { error: txErr } = await admin.rpc("atomic_transfer_license", {
      p_license_id: lic.id,
      p_old_device_id: oldDeviceId,
      p_new_device_id: deviceId,
      p_platform: platform,
      p_device_label: deviceLabel,
      p_max_transfers: MAX_TRANSFERS_PER_30_DAYS,
    });
    if (txErr) {
      if (txErr.message?.includes("TRANSFER_LIMIT")) {
        return json({ error: "Transfer limit reached (max 2 transfers per 30 days). Contact support." }, 429);
      }
      if (txErr.message?.includes("OLD_DEVICE_NOT_FOUND")) {
        return json({ error: "Old device is not registered on this license" }, 404);
      }
      return json({ error: "Transfer failed" }, 500);
    }
  } else {
    nextRenewalSecret = generateRenewalSecretHex();
    const prevSecretHash = clientRenewalSecret
      ? await sha256Hex(clientRenewalSecret)
      : null;
    const nextSecretHash = await sha256Hex(nextRenewalSecret);

    const { error: regErr } = await admin.rpc("atomic_register_device", {
      p_license_id: lic.id,
      p_device_id: deviceId,
      p_platform: platform,
      p_device_label: deviceLabel,
      p_max_devices: lic.max_devices,
      p_prev_secret_hash: prevSecretHash,
      p_next_secret_hash: nextSecretHash,
    });
    if (regErr) {
      if (regErr.message?.includes("CLONE_DETECTED")) {
        return json(
          { error: "Renewal token mismatch — possible cloned license detected." },
          409,
        );
      }
      if (regErr.message?.includes("DEVICE_LIMIT")) {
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
      return json({ error: "Failed to register device" }, 500);
    }
  }

  const companyProfile =
    lic.company_profile && typeof lic.company_profile === "object"
      ? lic.company_profile
      : null;
  return json({
    payload,
    sig,
    company_profile: companyProfile,
    ...(nextRenewalSecret ? { renewal_secret: nextRenewalSecret } : {}),
  });
});
