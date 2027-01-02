import crypto from "node:crypto";
import { Hono } from "hono";
import { cors } from "hono/cors";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { Pool } from "pg";
import { attachDatabasePool } from "@neon/functions";

const MAX_TRANSFERS_PER_30_DAYS = 2;
const PKCS8_ED25519_PREFIX = Buffer.from(
  "302e020100300506032b657004220420",
  "hex",
);

// Pool created at module scope and attached so idle disconnects don't crash isolates.
const databaseUrl = process.env.DATABASE_URL;
if (!databaseUrl) {
  throw new Error("DATABASE_URL is required");
}
const pool = new Pool({ connectionString: databaseUrl, max: 5 });
attachDatabasePool(pool);

const jwksUrl = process.env.NEON_AUTH_JWKS_URL;
const authBaseUrl = (process.env.NEON_AUTH_BASE_URL ?? "").replace(/\/$/, "");
const jwks = jwksUrl ? createRemoteJWKSet(new URL(jwksUrl)) : null;

interface TableConfig {
  tenantScoped: "self" | "shop_id" | "invoice_id" | "purchase_id";
  adminOnlyRead?: boolean;
  adminOnlyWrite?: boolean;
  adminOnlyUpdate?: boolean;
  appendOnly?: boolean;
  columns: readonly string[];
}

const TABLES: Record<string, TableConfig> = {
  shops: {
    tenantScoped: "self",
    adminOnlyUpdate: true,
    columns: [
      "id", "name", "owner_name", "phone", "email", "address", "state_code",
      "state_name", "gstin", "doc_mode", "upi_id", "bank_details", "terms_text",
      "footer_note", "logo_path", "signature_path", "invoice_prefix",
      "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  product_groups: {
    tenantScoped: "shop_id",
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "group_name", "hsn_code", "default_gst_rate_bps",
      "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  suppliers: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "name", "phone", "address", "city", "pin_code", "country",
      "email", "state_code", "gstin", "pan_no", "contact_person", "contact_no",
      "bank_name", "bank_account_no", "ifsc_code", "opening_balance_paise",
      "opening_balance_type", "notes", "created_at", "updated_at", "deleted_at",
      "device_id",
    ],
  },
  products: {
    tenantScoped: "shop_id",
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "group_id", "supplier_id", "name", "name_hi",
      "print_name", "brand", "barcode", "sku", "category", "unit", "size",
      "hsn_code", "gst_rate_bps", "mrp_paise", "cost_price_paise",
      "selling_price_paise", "margin_bps", "tax_inclusive",
      "low_stock_threshold", "image_path", "is_active", "created_at",
      "updated_at", "deleted_at", "device_id",
    ],
  },
  customers: {
    tenantScoped: "shop_id",
    adminOnlyUpdate: true,
    columns: [
      "id", "shop_id", "name", "phone", "address", "state_code", "gstin",
      "consent_given", "consent_at", "notes", "created_at", "updated_at",
      "deleted_at", "device_id",
    ],
  },
  templates: {
    tenantScoped: "shop_id",
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "name", "paper_size", "doc_type", "version",
      "is_default", "config_json", "created_at", "updated_at", "deleted_at",
      "device_id",
    ],
  },
  invoices: {
    tenantScoped: "shop_id",
    adminOnlyUpdate: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "invoice_number", "invoice_seq", "financial_year",
      "doc_type", "supply_type", "place_of_supply", "invoice_date",
      "customer_id", "customer_name_snapshot", "customer_phone_snapshot",
      "customer_gstin_snapshot", "subtotal_paise", "item_discount_paise",
      "bill_discount_type", "bill_discount_value", "bill_discount_paise",
      "taxable_total_paise", "cgst_paise", "sgst_paise", "igst_paise",
      "round_off_paise", "grand_total_paise", "paid_paise", "due_paise",
      "payment_status", "status", "cancel_reason", "terms_snapshot", "notes",
      "template_id", "template_version", "template_snapshot_json", "created_by",
      "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  invoice_items: {
    tenantScoped: "invoice_id",
    adminOnlyUpdate: true,
    appendOnly: true,
    columns: [
      "id", "invoice_id", "product_id", "variant_id", "product_name_snapshot",
      "hsn_snapshot", "unit_snapshot", "barcode_snapshot", "qty_milli",
      "mrp_paise", "cost_price_paise", "unit_price_paise", "discount_type",
      "discount_value", "discount_paise", "taxable_paise", "gst_rate_bps",
      "cgst_paise", "sgst_paise", "igst_paise", "line_total_paise",
      "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  payments: {
    tenantScoped: "shop_id",
    adminOnlyUpdate: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "invoice_id", "customer_id", "payment_date", "method",
      "amount_paise", "reference_no", "notes", "created_by", "created_at",
      "updated_at", "deleted_at", "device_id",
    ],
  },
  purchases: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "purchase_number", "purchase_date", "supplier_id",
      "supplier_name_snapshot", "supplier_invoice_no", "total_paise",
      "paid_paise", "due_paise", "notes", "created_by", "created_at",
      "updated_at", "deleted_at", "device_id",
    ],
  },
  purchase_items: {
    tenantScoped: "purchase_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    appendOnly: true,
    columns: [
      "id", "purchase_id", "product_id", "variant_id", "hsn_code", "qty_milli",
      "cost_price_paise", "selling_price_paise", "margin_bps", "gst_rate_bps",
      "line_total_paise", "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  stock_movements: {
    tenantScoped: "shop_id",
    adminOnlyUpdate: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "product_id", "variant_id", "movement_type",
      "qty_delta_milli", "unit_cost_paise", "ref_type", "ref_id", "note",
      "created_by", "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  credit_notes: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "note_number", "note_date", "invoice_id", "customer_id",
      "reason", "taxable_paise", "cgst_paise", "sgst_paise", "igst_paise",
      "total_paise", "items_json", "refund_method", "created_by", "created_at",
      "updated_at", "deleted_at", "device_id",
    ],
  },
  debit_notes: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "note_number", "note_date", "supplier_id", "invoice_id",
      "party_name", "reason", "taxable_paise", "gst_paise", "total_paise",
      "created_by", "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  supplier_payments: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    appendOnly: true,
    columns: [
      "id", "shop_id", "supplier_id", "purchase_id", "payment_date", "method",
      "amount_paise", "reference_no", "notes", "created_by", "created_at",
      "updated_at", "deleted_at", "device_id",
    ],
  },
  expenses: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "expense_date", "category", "description", "paid_to",
      "paid_by", "payment_ref_no", "amount_paise", "payment_method",
      "created_by", "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
  settings: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "key", "value", "created_at", "updated_at",
      "deleted_at", "device_id",
    ],
  },
  document_sequences: {
    tenantScoped: "shop_id",
    adminOnlyRead: true,
    adminOnlyWrite: true,
    columns: [
      "id", "shop_id", "doc_key", "label", "prefix", "next_seq",
      "format_pattern", "min_digits", "reset_monthly", "last_reset_ym",
      "created_at", "updated_at", "deleted_at", "device_id",
    ],
  },
};

function sha256Hex(text: string): string {
  return crypto.createHash("sha256").update(text, "utf8").digest("hex");
}

function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(Buffer.from(a, "utf8"), Buffer.from(b, "utf8"));
}

function signCanonicalPayload(
  payload: Record<string, unknown>,
  rawSecret: string,
): string {
  const cleaned = rawSecret
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/[\s"']/g, "")
    .replace(/-/g, "+")
    .replace(/_/g, "/");
  const bytes = Buffer.from(cleaned, "base64");
  let pkcs8: Buffer;
  if (bytes.length === 48) {
    pkcs8 = bytes;
  } else {
    const seed = bytes.length === 64 ? bytes.subarray(0, 32) : bytes;
    if (seed.length !== 32) {
      throw new Error(
        `ED25519_PRIVATE_KEY_B64 must be 32, 48, or 64 bytes (got ${bytes.length})`,
      );
    }
    pkcs8 = Buffer.concat([PKCS8_ED25519_PREFIX, seed]);
  }
  const key = crypto.createPrivateKey({
    key: pkcs8,
    format: "der",
    type: "pkcs8",
  });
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
  const sig = crypto.sign(null, Buffer.from(canonical, "utf8"), key);
  return sig.toString("base64");
}

interface VerifiedUser {
  userId: string;
  email: string;
  emailVerified: boolean;
}

async function verifyBearerUser(req: Request): Promise<VerifiedUser | null> {
  if (!jwks) return null;
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return null;
  const token = auth.slice(7).trim();
  if (!token) return null;
  try {
    const issuerOrigin = authBaseUrl ? new URL(authBaseUrl).origin : undefined;
    const { payload } = await jwtVerify(token, jwks, {
      ...(issuerOrigin ? { issuer: issuerOrigin } : {}),
    });
    const userId = String(payload.sub ?? "").trim();
    if (!userId) return null;
    const email = String(payload.email ?? "").trim().toLowerCase();
    const emailVerified = Boolean(
      payload.emailVerified ?? payload.email_verified ?? false,
    );
    return { userId, email, emailVerified };
  } catch {
    return null;
  }
}

async function getActiveMembership(
  userId: string,
): Promise<{ shopId: string; role: string } | null> {
  const { rows } = await pool.query<{ shop_id: string; role: string }>(
    `select shop_id, role from public.shop_members
     where user_id = $1 and revoked_at is null
     order by created_at asc limit 1`,
    [userId],
  );
  if (rows.length === 0) return null;
  return { shopId: rows[0].shop_id, role: rows[0].role };
}

function isAdminRole(role: string): boolean {
  return role === "owner" || role === "admin";
}

function pgErrorStatus(err: unknown): { status: number; message: string } {
  const code = (err as { code?: string })?.code ?? "";
  const message = err instanceof Error ? err.message : String(err);
  if (code === "23505" || code === "P0003" || code === "P0004") {
    return { status: 409, message };
  }
  if (code === "42501") return { status: 403, message };
  if (code === "22023" || code === "23502" || code === "23514") {
    return { status: 400, message };
  }
  return { status: 500, message: "Database error" };
}

const app = new Hono();
app.use("*", cors());

app.get("/", (c) => c.json({ ok: true, service: "shopbill-neon-api" }));

app.get("/health", async (c) => {
  await pool.query("select 1");
  return c.json({
    ok: true,
    db: true,
    authConfigured: Boolean(jwks),
    signingConfigured: Boolean(process.env.ED25519_PRIVATE_KEY_B64),
  });
});

// ---------------- Server-side Trial Ledger ----------------

app.post("/functions/v1/trial-check", async (c) => {
  let body: Record<string, unknown>;
  try {
    body = (await c.req.json()) as Record<string, unknown>;
  } catch {
    return c.json({ error: "Invalid JSON body" }, 400);
  }
  const deviceId =
    typeof body.device_id === "string" ? body.device_id.trim() : "";
  const platform =
    typeof body.platform === "string"
      ? body.platform.trim().toLowerCase().slice(0, 24)
      : "";
  if (!/^[A-Za-z0-9_-]{6,128}$/.test(deviceId)) {
    return c.json({ error: "Invalid device_id" }, 400);
  }
  const res = await pool.query<{
    device_id: string;
    first_seen_at: string;
    server_now: string;
  }>(
    `insert into public.device_trials (device_id, platform)
     values ($1, $2)
     on conflict (device_id) do update
       set last_seen_at = now(),
           platform = case when public.device_trials.platform = '' then excluded.platform else public.device_trials.platform end
     returning device_id, first_seen_at, now() as server_now`,
    [deviceId, platform],
  );
  const row = res.rows[0];
  const firstSeen = new Date(row.first_seen_at);
  const serverNow = new Date(row.server_now);
  const expiresAt = new Date(firstSeen.getTime() + 7 * 24 * 60 * 60 * 1000);
  return c.json({
    device_id: row.device_id,
    first_seen_at: firstSeen.toISOString(),
    server_now: serverNow.toISOString(),
    expires_at: expiresAt.toISOString(),
    expired: serverNow.getTime() > expiresAt.getTime(),
  });
});

// ---------------- Licensing Endpoint (same contract as Supabase Edge Fn) ----------------

app.post("/functions/v1/activate-license", async (c) => {
  const privSeedB64 = process.env.ED25519_PRIVATE_KEY_B64;
  if (!privSeedB64) {
    return c.json({ error: "Server signing key not configured" }, 500);
  }

  const body = (await c.req.json().catch(() => ({}))) as Record<string, unknown>;
  const action = String(body.action ?? "activate");
  if (
    action !== "activate" &&
    action !== "transfer" &&
    action !== "activate_key" &&
    action !== "allocate_series"
  ) {
    return c.json({ error: "Invalid action" }, 400);
  }

  const licenseKey = String(body.license_key ?? "").trim().toUpperCase();
  const activationKey = String(body.activation_key ?? "").trim().toUpperCase();
  const deviceId = String(body.device_id ?? "").trim();
  const platform = String(body.platform ?? "android").trim().toLowerCase();
  const deviceLabel = String(body.device_label ?? "").trim();
  const oldDeviceId = String(body.old_device_id ?? "").trim();
  const excludeSeries = String(body.exclude_series ?? "").trim().toUpperCase();
  const clientRenewalSecret = String(body.renewal_secret ?? "").trim();

  if (!licenseKey || !deviceId) {
    return c.json({ error: "license_key and device_id required" }, 400);
  }
  if (action === "activate_key" && !activationKey) {
    return c.json({ error: "activation_key required" }, 400);
  }
  if (!["linux", "windows", "android"].includes(platform)) {
    return c.json({ error: "Invalid platform" }, 400);
  }

  let callerEmail = "";
  if (
    action !== "activate_key" &&
    !(action === "allocate_series" && activationKey)
  ) {
    const user = await verifyBearerUser(c.req.raw);
    if (!user || !user.email) {
      return c.json(
        { error: "Invalid or expired email verification session" },
        401,
      );
    }
    if (!user.emailVerified) {
      return c.json({ error: "Email address not confirmed." }, 403);
    }
    callerEmail = user.email;
  }

  // Atomic DB-backed rate limiting by IP and serial.
  const clientIp = (
    c.req.header("cf-connecting-ip") ??
    c.req.header("x-forwarded-for")?.split(",")[0] ??
    "unknown"
  ).trim();
  for (const [bucket, maxAttempts] of [
    [`ip:${clientIp}`, 20],
    [`serial:${licenseKey}`, 10],
  ] as const) {
    const { rows } = await pool.query<{ retry: number }>(
      "select public.consume_license_rate_limit($1, $2, 900) as retry",
      [bucket, maxAttempts],
    );
    const retryAfter = rows[0]?.retry ?? 0;
    if (retryAfter > 0) {
      return c.json(
        {
          error: `Too many attempts. Try again in ${retryAfter} seconds.`,
          retry_after_seconds: retryAfter,
        },
        429,
        { "Retry-After": String(retryAfter) },
      );
    }
  }

  const licRes = await pool.query(
    "select * from public.licenses where license_key = $1 limit 1",
    [licenseKey],
  );
  const lic = licRes.rows[0] as Record<string, unknown> | undefined;
  if (!lic) {
    return action === "activate_key" || action === "allocate_series"
      ? c.json({ error: "Invalid serial or activation key." }, 403)
      : c.json({ error: "Invalid license key or credentials." }, 403);
  }

  if (
    action === "activate_key" ||
    (action === "allocate_series" && activationKey)
  ) {
    const expectedHash = String(lic.activation_key_hash ?? "")
      .trim()
      .toLowerCase();
    const gotHash = sha256Hex(activationKey);
    if (!expectedHash || !timingSafeEqualHex(expectedHash, gotHash)) {
      return c.json({ error: "Invalid serial or activation key." }, 403);
    }
    callerEmail = String(lic.owner_email ?? "").toLowerCase();
  }

  if (lic.status !== "active") {
    return c.json({ error: `License is ${lic.status}` }, 403);
  }
  if (
    lic.expires_at &&
    new Date(String(lic.expires_at)).getTime() < Date.now()
  ) {
    return c.json({ error: "License has expired" }, 403);
  }
  if (lic.plan === "desktop_only" && platform === "android") {
    return c.json(
      { error: "Desktop Only license cannot be activated on Android." },
      403,
    );
  }
  if (lic.plan === "mobile_only" && platform !== "android") {
    return c.json(
      { error: "Mobile Only license cannot be activated on desktop." },
      403,
    );
  }

  const licId = String(lic.id);
  if (action === "allocate_series") {
    const { rows } = await pool.query<{
      device_id: string;
      series_code: string;
    }>(
      "select device_id, series_code from public.device_series where license_id = $1",
      [licId],
    );
    const existingRow = rows.find((r) => r.device_id === deviceId);
    if (existingRow && existingRow.series_code !== excludeSeries) {
      return c.json({ series_code: existingRow.series_code });
    }
    const used = new Set(rows.map((r) => r.series_code.toUpperCase()));
    if (excludeSeries) used.add(excludeSeries);
    const candidates: string[] = [];
    for (let ch = 65; ch <= 90; ch++) candidates.push(String.fromCharCode(ch));
    for (let ch = 65; ch <= 90; ch++) {
      for (let d = 1; d <= 9; d++) {
        candidates.push(`${String.fromCharCode(ch)}${d}`);
      }
    }
    const nextCode = candidates.find((code) => !used.has(code));
    if (!nextCode) return c.json({ error: "No unused series codes left" }, 409);
    await pool.query(
      `insert into public.device_series (license_id, device_id, series_code)
       values ($1, $2, $3)
       on conflict (license_id, device_id) do update set series_code = excluded.series_code`,
      [licId, deviceId, nextCode],
    );
    return c.json({ series_code: nextCode });
  }

  if (action !== "activate_key") {
    if (!lic.owner_email) {
      const claimRes = await pool.query(
        `update public.licenses
         set owner_email = $1, updated_at = now()
         where id = $2 and owner_email is null
         returning owner_email`,
        [callerEmail, licId],
      );
      if (claimRes.rowCount === 0) {
        const reload = await pool.query<{ owner_email: string | null }>(
          "select owner_email from public.licenses where id = $1",
          [licId],
        );
        if (
          String(reload.rows[0]?.owner_email ?? "").toLowerCase() !== callerEmail
        ) {
          return c.json(
            { error: "This license key is registered to another email." },
            403,
          );
        }
      }
    } else if (String(lic.owner_email).toLowerCase() !== callerEmail) {
      return c.json(
        { error: "This license key is registered to another email." },
        403,
      );
    }
  }

  const devRes = await pool.query(
    `select device_id, platform, device_label, last_activated_at
     from public.license_devices where license_id = $1`,
    [licId],
  );
  const existing = devRes.rows;

  const expiresIso = lic.expires_at
    ? new Date(String(lic.expires_at)).toISOString()
    : null;
  const payload = {
    v: 1,
    license_key: String(lic.license_key),
    email: callerEmail,
    plan: String(lic.plan),
    device_id: deviceId,
    issued_at: new Date().toISOString(),
    expires_at: expiresIso,
  };
  let sig: string;
  try {
    sig = signCanonicalPayload(payload, privSeedB64);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return c.json({ error: `Signing failed: ${msg}` }, 500);
  }

  let nextRenewalSecret: string | null = null;
  if (action === "transfer") {
    if (!oldDeviceId) {
      return c.json({ error: "old_device_id required for transfer" }, 400);
    }
    if (oldDeviceId === deviceId) {
      return c.json({ error: "New device must differ from old device." }, 400);
    }
    try {
      await pool.query(
        "select public.atomic_transfer_license($1, $2, $3, $4, $5, $6)",
        [licId, oldDeviceId, deviceId, platform, deviceLabel, MAX_TRANSFERS_PER_30_DAYS],
      );
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (msg.includes("TRANSFER_LIMIT")) {
        return c.json(
          {
            error:
              "Transfer limit reached (max 2 transfers per 30 days). Contact support.",
          },
          429,
        );
      }
      if (msg.includes("OLD_DEVICE_NOT_FOUND")) {
        return c.json(
          { error: "Old device is not registered on this license" },
          404,
        );
      }
      return c.json({ error: "Transfer failed" }, 500);
    }
  } else {
    nextRenewalSecret = crypto.randomBytes(32).toString("hex");
    const prevHash = clientRenewalSecret ? sha256Hex(clientRenewalSecret) : null;
    const nextHash = sha256Hex(nextRenewalSecret);
    try {
      await pool.query(
        "select public.atomic_register_device($1, $2, $3, $4, $5, $6, $7)",
        [
          licId,
          deviceId,
          platform,
          deviceLabel,
          Number(lic.max_devices),
          prevHash,
          nextHash,
        ],
      );
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (msg.includes("CLONE_DETECTED")) {
        return c.json(
          {
            error:
              "Renewal token mismatch — possible cloned license detected.",
          },
          409,
        );
      }
      if (msg.includes("DEVICE_LIMIT")) {
        return action === "activate_key"
          ? c.json(
              {
                error:
                  "This license is permanently allocated to another device.",
              },
              409,
            )
          : c.json(
              {
                error: `License is already active on ${lic.max_devices}/${lic.max_devices} device(s).`,
                devices: existing,
              },
              409,
            );
      }
      return c.json({ error: "Failed to register device" }, 500);
    }
  }

  const companyProfile =
    lic.company_profile && typeof lic.company_profile === "object"
      ? lic.company_profile
      : null;
  return c.json({
    payload,
    sig,
    company_profile: companyProfile,
    ...(nextRenewalSecret ? { renewal_secret: nextRenewalSecret } : {}),
  });
});

// ---------------- Authenticated Multi-Tenant Sync Routes ----------------

app.get("/rest/v1/shop_members", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const { rows } = await pool.query(
    `select shop_id, role, created_at from public.shop_members
     where user_id = $1 and revoked_at is null
     order by created_at asc limit 1`,
    [user.userId],
  );
  return c.json(rows);
});

app.post("/rest/v1/rpc/claim_shop", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const body = (await c.req.json().catch(() => ({}))) as {
    target_shop_id?: string;
  };
  const shopId = String(body.target_shop_id ?? "").trim();
  if (!shopId) return c.json({ error: "target_shop_id required" }, 400);

  const client = await pool.connect();
  try {
    await client.query("begin");
    await client.query(
      `insert into public.shop_owners (shop_id, owner_user_id)
       values ($1, $2) on conflict (shop_id) do nothing`,
      [shopId, user.userId],
    );
    const ownerRes = await client.query<{ owner_user_id: string }>(
      "select owner_user_id from public.shop_owners where shop_id = $1",
      [shopId],
    );
    if (ownerRes.rows[0]?.owner_user_id !== user.userId) {
      await client.query("rollback");
      return c.json(
        { error: "Shop is already claimed by another account" },
        403,
      );
    }
    await client.query(
      `insert into public.shop_members (user_id, shop_id, role, revoked_at)
       values ($1, $2, 'owner', null)
       on conflict (user_id, shop_id) do nothing`,
      [user.userId, shopId],
    );
    await client.query("commit");
    return c.json(shopId);
  } catch (err) {
    await client.query("rollback");
    const mapped = pgErrorStatus(err);
    return c.json({ error: mapped.message }, mapped.status as 400 | 403 | 409 | 500);
  } finally {
    client.release();
  }
});

app.post("/rest/v1/rpc/revoke_shop_member", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const membership = await getActiveMembership(user.userId);
  if (!membership || !isAdminRole(membership.role)) {
    return c.json({ error: "Admin permission required" }, 403);
  }
  const body = (await c.req.json().catch(() => ({}))) as {
    target_shop_id?: string;
    target_user_id?: string;
  };
  const shopId = String(body.target_shop_id ?? "").trim();
  const targetUserId = String(body.target_user_id ?? "").trim();
  if (shopId !== membership.shopId || !targetUserId) {
    return c.json({ error: "Forbidden or invalid member" }, 403);
  }
  const ownerRes = await pool.query<{ owner_user_id: string }>(
    "select owner_user_id from public.shop_owners where shop_id = $1",
    [shopId],
  );
  if (ownerRes.rows[0]?.owner_user_id === targetUserId) {
    return c.json({ error: "Cannot revoke the shop owner" }, 403);
  }
  await pool.query(
    `update public.shop_members set revoked_at = now()
     where shop_id = $1 and user_id = $2 and revoked_at is null`,
    [shopId, targetUserId],
  );
  return c.json({ ok: true });
});

app.post("/rest/v1/rpc/push_invoice_bundle", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const membership = await getActiveMembership(user.userId);
  if (!membership) return c.json({ error: "No active shop membership" }, 403);

  const body = (await c.req.json().catch(() => ({}))) as {
    p_invoice?: Record<string, unknown>;
    p_items?: Array<Record<string, unknown>>;
    p_payments?: Array<Record<string, unknown>>;
    p_movements?: Array<Record<string, unknown>>;
  };
  const invoice = body.p_invoice;
  if (!invoice || String(invoice.shop_id ?? "") !== membership.shopId) {
    return c.json({ error: "Forbidden shop_id" }, 403);
  }
  const payments = body.p_payments ?? [];
  const movements = body.p_movements ?? [];
  if (payments.some((p) => String(p.shop_id ?? "") !== membership.shopId)) {
    return c.json({ error: "Forbidden payment shop_id" }, 403);
  }
  if (movements.some((m) => String(m.shop_id ?? "") !== membership.shopId)) {
    return c.json({ error: "Forbidden stock_movement shop_id" }, 403);
  }
  try {
    await pool.query(
      "select public.push_invoice_bundle($1::jsonb, $2::jsonb, $3::jsonb, $4::jsonb)",
      [
        JSON.stringify(invoice),
        JSON.stringify(body.p_items ?? []),
        JSON.stringify(payments),
        JSON.stringify(movements),
      ],
    );
    return c.json({ ok: true });
  } catch (err) {
    const mapped = pgErrorStatus(err);
    return c.json({ error: mapped.message }, mapped.status as 400 | 403 | 409 | 500);
  }
});

app.get("/rest/v1/:table", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const membership = await getActiveMembership(user.userId);
  if (!membership) return c.json({ error: "No active shop membership" }, 403);

  const table = c.req.param("table");
  const cfg = TABLES[table];
  if (!cfg) return c.json({ error: "Unknown table" }, 404);
  if (cfg.adminOnlyRead && !isAdminRole(membership.role)) {
    return c.json([], 200);
  }

  const seqParam = c.req.query("server_seq") ?? "gt.0";
  const afterSeq = Math.max(0, Number(seqParam.replace(/^gt\./, "")) || 0);
  const limit = Math.min(500, Math.max(1, Number(c.req.query("limit") ?? 200) || 200));

  let sql: string;
  if (cfg.tenantScoped === "self") {
    sql = `select * from public.${table} where id = $1 and server_seq > $2 order by server_seq asc limit $3`;
  } else if (cfg.tenantScoped === "invoice_id") {
    sql = `select t.* from public.${table} t join public.invoices i on i.id = t.invoice_id
           where i.shop_id = $1 and t.server_seq > $2 order by t.server_seq asc limit $3`;
  } else if (cfg.tenantScoped === "purchase_id") {
    sql = `select t.* from public.${table} t join public.purchases p on p.id = t.purchase_id
           where p.shop_id = $1 and t.server_seq > $2 order by t.server_seq asc limit $3`;
  } else {
    sql = `select * from public.${table} where shop_id = $1 and server_seq > $2 order by server_seq asc limit $3`;
  }
  const { rows } = await pool.query(sql, [membership.shopId, afterSeq, limit]);
  return c.json(rows);
});

app.post("/rest/v1/:table", async (c) => {
  const user = await verifyBearerUser(c.req.raw);
  if (!user) return c.json({ error: "Unauthorized" }, 401);
  const membership = await getActiveMembership(user.userId);
  if (!membership) return c.json({ error: "No active shop membership" }, 403);

  const table = c.req.param("table");
  const cfg = TABLES[table];
  if (!cfg) return c.json({ error: "Unknown table" }, 404);
  if (cfg.adminOnlyWrite && !isAdminRole(membership.role)) {
    return c.json({ error: "Admin permission required" }, 403);
  }

  const rawBody = await c.req.json().catch(() => null);
  const records = (Array.isArray(rawBody) ? rawBody : rawBody ? [rawBody] : []) as Array<
    Record<string, unknown>
  >;
  if (records.length === 0) return c.json({ ok: true });

  const prefer = c.req.header("Prefer") ?? "";
  const ignoreDup = prefer.includes("ignore-duplicates") || cfg.appendOnly === true;
  const allowUpdate = !ignoreDup && (!cfg.adminOnlyUpdate || isAdminRole(membership.role));

  const client = await pool.connect();
  try {
    await client.query("begin");
    for (const rec of records) {
      if (cfg.tenantScoped === "self") {
        if (String(rec.id ?? "") !== membership.shopId) {
          throw Object.assign(new Error("Forbidden shop id"), { code: "42501" });
        }
      } else if (cfg.tenantScoped === "shop_id") {
        if (String(rec.shop_id ?? "") !== membership.shopId) {
          throw Object.assign(new Error("Forbidden shop_id"), { code: "42501" });
        }
      } else if (cfg.tenantScoped === "invoice_id") {
        const inv = await client.query(
          "select 1 from public.invoices where id = $1 and shop_id = $2",
          [String(rec.invoice_id ?? ""), membership.shopId],
        );
        if (inv.rowCount === 0) {
          throw Object.assign(new Error("Forbidden invoice_id"), { code: "42501" });
        }
      } else if (cfg.tenantScoped === "purchase_id") {
        const pur = await client.query(
          "select 1 from public.purchases where id = $1 and shop_id = $2",
          [String(rec.purchase_id ?? ""), membership.shopId],
        );
        if (pur.rowCount === 0) {
          throw Object.assign(new Error("Forbidden purchase_id"), { code: "42501" });
        }
      }

      const presentCols = cfg.columns.filter((col) =>
        Object.prototype.hasOwnProperty.call(rec, col),
      );
      if (!presentCols.includes("id")) {
        throw Object.assign(new Error("Row id is required"), { code: "22023" });
      }
      const placeholders = presentCols.map((_, idx) => `$${idx + 1}`).join(", ");
      const values = presentCols.map((col) => rec[col]);
      let conflictClause = "on conflict (id) do nothing";
      if (allowUpdate) {
        const updates = presentCols
          .filter((col) => col !== "id" && col !== "shop_id")
          .map((col) => `${col} = excluded.${col}`)
          .join(", ");
        if (updates) {
          conflictClause = `on conflict (id) do update set ${updates}`;
        }
      }
      await client.query(
        `insert into public.${table} (${presentCols.join(", ")}) values (${placeholders}) ${conflictClause}`,
        values,
      );
    }
    await client.query("commit");
    return c.body(null, 204);
  } catch (err) {
    await client.query("rollback");
    const mapped = pgErrorStatus(err);
    return c.json({ error: mapped.message }, mapped.status as 400 | 403 | 409 | 500);
  } finally {
    client.release();
  }
});

export default app;
