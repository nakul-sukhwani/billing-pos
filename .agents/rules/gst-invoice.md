---
trigger: model_decision
---
# GST Invoice Rules (CGST Rule 46)
- Unique sequential invoice number, maximum 16 characters (e.g. `PC-2627-00001`).
- Mandatory particulars on Tax Invoice: supplier name/address/GSTIN, invoice date, buyer details (when applicable), HSN/SAC code, taxable value, tax rate, CGST+SGST (intra-state) or IGST (inter-state), round-off, grand total, and amount in Indian words.
- Unregistered or composition scheme shops must emit `Bill of Supply` without GST tax split.
- Saved invoices are immutable: cancel or issue a credit note only. Confirm final wording with a CA before commercial release.
