# Invoice Screen Features — Reference Analysis

Source: screenshot of **BillSoft 9.3** (`Unsaved Invoice` dialog, `Matangi Collections - MATANGI SAREES (ADMIN)`).

---

## 1. Invoice Information Header
- **Invoice Type** (dropdown, e.g., `Non GST` — toggles `Tax (%)`, `Cess (%)`, and `Customer GSTIN`)
- **Invoice No.*** (editable text box, e.g., `INV-4789`)
- **Date*** (date picker)
- **Place of Supply*** (state dropdown, e.g., `Uttar Pradesh`)
- **Due Date** (date picker) + **`Credit Period`** inline link
- **Bill To** radio toggle: `Cash A/c` | `Customer A/c`
- **Contact No.** (phone input)
- **Customer*** (text/search input, defaults to `CASH`) + **`Retail`** inline link (customer/price tier)
- **Address** (text input) + **`Add Shipping`** inline link (separate shipping address)
- **Customer GSTIN** (text input, muted/inactive for `Cash A/c` or `Non GST`)

## 2. Particulars (Item Entry Bar)
- **Barcode** (highlighted scan-ready input)
- **Item Name*** (search/autocomplete input) with inline **`+`** (quick-add product) and **Search** icon buttons
- **Unit*** (dropdown)
- **Quantity*** (numeric input)
- **Sale Price*** (`₹`) with inline **calculator** icon
- **M.R.P.** (`₹`)
- **Disc. (%)** (`%`) with inline **calculator** icon
- **Tax (%)** (dropdown — disabled under `Non GST`)
- **Cess (%)** (dropdown — disabled under `Non GST`)
- **Amount** (`₹`, auto-calculated line total)
- **Item Tag | Item Code** radio toggle
- **Item Description** (scrollable multi-line text area)
- Secondary **Barcode** field + **`+`** (add line item to grid) button

## 3. Line-Item Table Columns
| # | Column |
| :-: | :--- |
| 1 | `S.No` |
| 2 | `Item Name` |
| 3 | `Tag` |
| 4 | `Quantity` |
| 5 | `Unit` |
| 6 | `Unit Price` |
| 7 | `Disc (%)` |
| 8 | `Net Price` |
| 9 | `Amount Before Tax` |

## 4. Footer, Terms, Split Payment & Totals
- **Summary / Staff:**
  - `Total Quantity` counter
  - `Sold By` dropdown (salesperson tracking)
- **Optional expandable toggles (checkboxes):**
  - `Add'l discount` (bill-level discount)
  - `Add reference`
  - `Add shipping` (shipping charge)
- **Notes:**
  - `Delivery Terms`
  - `Remarks (Private Use)` (internal notes, non-printed)
- **Split Payment (`Payment 1` | `Payment 2` tabs):**
  - `Date` (date picker)
  - `Mode` (dropdown, e.g., `Cash`)
  - `Txn. ID` (reference / UPI / card ID)
  - `Amount` (`₹`)
- **Totals:**
  - `Sub Total` (`₹ 0.00`)
  - `TOTAL AMOUNT` (`₹ 0.00`)

## 5. Dialog Bottom Action Bar
- **Left utility icons:** Bell (reminders), Calculator, Truck (delivery/shipping), Cash/Notes, Hand (hold bill), Search, Refresh
- **Right:** `Balance : ₹ 0.00`, **`Save and Print`**, **`Save`**

## 6. Visible Background Status / Shortcut Bar
- `Daily Summary`
- `Stock Summary`
- `Business Analysis`
- `Cash Book`
- `Ledgers`
- Right icons: Favorites (star), Video help (YouTube icon)
