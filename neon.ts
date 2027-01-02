import { defineConfig } from "@neon/config/v1";

export default defineConfig({
  preview: {
    realtime: true,
  },
  auth: true,
  aiGateway: true,
  functions: {
    shopbill: {
      name: "ShopBill Cloud API (Sync + Licensing)",
      source: "./neon/functions/shopbill/index.ts",
      env: {
        ED25519_PRIVATE_KEY_B64: {
          value: process.env.ED25519_PRIVATE_KEY_B64,
          required: true,
        },
      },
    },
  },
  buckets: {
    uploads: { access: "private" },
  },
  branch: (branch) => {
    if (branch.isDefault) {
      return {};
    }
    if (!branch.exists) {
      return { ttl: "7d" };
    }
    return {};
  },
});
