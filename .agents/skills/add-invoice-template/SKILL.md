---
name: add-invoice-template
description: Add a new JSON invoice template preset for ShopBill (A4, A5, 80mm, or 58mm).
---
# Add an Invoice Template

1. Add the JSON preset to both `database/seeds/default_templates.json` and `defaultTemplatesSeed` in `backend/lib/data/database/schema_sql.dart`.
2. Allowed `paper_size` values: `'A4'`, `'A5'`, `'80mm'`, `'58mm'`.
3. Include all config flags: `theme`, `logo_position`, `accent_color`, `font_size`, `show_hsn`, `show_mrp`, `show_discount`, `show_tax_split`, `show_signature`, `show_upi_qr`, `show_bank_details`, `show_amount_words`, `show_terms`, `header_title`.
4. Keep `accent_color` hex restrained and legible on white paper (`#0F6B4E`, `#165A8A`, `#1A2630`, `#1C242B`) — avoid neon or violet.
5. Verify rendering via `InvoicePdfRenderer.printInvoice` (**Settings -> Templates -> Test Print**) and confirm `Bill of Supply` hides GST tax split.
