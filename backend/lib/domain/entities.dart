/// Pure Dart domain entities for ShopBill (zero Flutter imports).
library;

import '../core/tax_calculator.dart';

/// Indian GST State Codes for Place of Supply (`CGST+SGST` vs `IGST`).
const Map<String, String> indianStateCodes = {
  '01': 'Jammu & Kashmir',
  '02': 'Himachal Pradesh',
  '03': 'Punjab',
  '04': 'Chandigarh',
  '05': 'Uttarakhand',
  '06': 'Haryana',
  '07': 'Delhi',
  '08': 'Rajasthan',
  '09': 'Uttar Pradesh',
  '10': 'Bihar',
  '11': 'Sikkim',
  '12': 'Arunachal Pradesh',
  '13': 'Nagaland',
  '14': 'Manipur',
  '15': 'Mizoram',
  '16': 'Tripura',
  '17': 'Meghalaya',
  '18': 'Assam',
  '19': 'West Bengal',
  '20': 'Jharkhand',
  '21': 'Odisha',
  '22': 'Chhattisgarh',
  '23': 'Madhya Pradesh',
  '24': 'Gujarat',
  '27': 'Maharashtra',
  '29': 'Karnataka',
  '30': 'Goa',
  '32': 'Kerala',
  '33': 'Tamil Nadu',
  '36': 'Telangana',
  '37': 'Andhra Pradesh',
};

enum UserRole { admin, cashier }

enum PaymentMethod { cash, upi, cheque, bank }

enum InvoiceStatus { active, cancelled, returnedPartial, returnedFull }

class Shop {
  const Shop({
    required this.id,
    required this.name,
    this.ownerName = '',
    this.phone = '',
    this.email = '',
    this.address = '',
    this.stateCode = '09',
    this.stateName = 'Uttar Pradesh',
    this.gstin = '',
    this.docMode = DocMode.taxInvoice,
    this.upiId = '',
    this.bankDetails = '',
    this.termsText =
        'Goods once sold will not be returned without original bill.',
    this.footerNote = 'Thank you for shopping with us!',
    this.logoPath = '',
    this.signaturePath = '',
    this.invoicePrefix = 'PC',
  });

  final String id;
  final String name;
  final String ownerName;
  final String phone;
  final String email;
  final String address;
  final String stateCode;
  final String stateName;
  final String gstin;
  final DocMode docMode;
  final String upiId;
  final String bankDetails;
  final String termsText;
  final String footerNote;
  final String logoPath;
  final String signaturePath;
  final String invoicePrefix;

  Shop copyWith({
    String? name,
    String? ownerName,
    String? phone,
    String? email,
    String? address,
    String? stateCode,
    String? stateName,
    String? gstin,
    DocMode? docMode,
    String? upiId,
    String? bankDetails,
    String? termsText,
    String? footerNote,
    String? logoPath,
    String? signaturePath,
    String? invoicePrefix,
  }) => Shop(
    id: id,
    name: name ?? this.name,
    ownerName: ownerName ?? this.ownerName,
    phone: phone ?? this.phone,
    email: email ?? this.email,
    address: address ?? this.address,
    stateCode: stateCode ?? this.stateCode,
    stateName: stateName ?? this.stateName,
    gstin: gstin ?? this.gstin,
    docMode: docMode ?? this.docMode,
    upiId: upiId ?? this.upiId,
    bankDetails: bankDetails ?? this.bankDetails,
    termsText: termsText ?? this.termsText,
    footerNote: footerNote ?? this.footerNote,
    logoPath: logoPath ?? this.logoPath,
    signaturePath: signaturePath ?? this.signaturePath,
    invoicePrefix: invoicePrefix ?? this.invoicePrefix,
  );
}

class AppUser {
  const AppUser({
    required this.id,
    required this.shopId,
    required this.username,
    required this.fullName,
    required this.role,
    this.isActive = true,
    this.lastLoginAt,
  });

  final String id;
  final String shopId;
  final String username;
  final String fullName;
  final UserRole role;
  final bool isActive;
  final String? lastLoginAt;
}

class ProductGroup {
  const ProductGroup({
    required this.id,
    required this.shopId,
    required this.groupName,
    required this.hsnCode,
    required this.defaultGstRateBps,
  });

  final String id;
  final String shopId;
  final String groupName;
  final String hsnCode;
  final int defaultGstRateBps;
}

class Product {
  const Product({
    required this.id,
    required this.shopId,
    this.groupId,
    this.groupName = '',
    this.supplierId,
    this.supplierName = '',
    required this.name,
    this.nameHi = '',
    this.printName = '',
    this.brand = '',
    this.barcode = '',
    this.sku = '',
    this.category = 'General',
    this.unit = 'PCS',
    this.size = '',
    this.hsnCode = '',
    this.gstRateBps = 0,
    required this.mrpPaise,
    required this.costPricePaise,
    required this.sellingPricePaise,
    this.marginBps = 0,
    this.taxInclusive = true,
    this.lowStockThreshold = 5,
    this.imagePath = '',
    this.stockMilli = 0,
    this.isActive = true,
  });

  final String id;
  final String shopId;
  final String? groupId;
  final String groupName;
  final String? supplierId;
  final String supplierName;
  final String name;
  final String nameHi;
  final String printName;
  final String brand;
  final String barcode;
  final String sku;
  final String category;
  final String unit;
  final String size;
  final String hsnCode;
  final int gstRateBps;
  final int mrpPaise;
  final int costPricePaise;
  final int sellingPricePaise;
  final int marginBps;
  final bool taxInclusive;
  final int lowStockThreshold;
  final String imagePath;
  final int stockMilli;
  final bool isActive;
}

class Customer {
  const Customer({
    required this.id,
    required this.shopId,
    required this.name,
    this.phone = '',
    this.address = '',
    this.stateCode = '09',
    this.gstin = '',
    this.consentGiven = false,
    this.consentAt,
    this.notes = '',
    this.duePaise = 0,
  });

  final String id;
  final String shopId;
  final String name;
  final String phone;
  final String address;
  final String stateCode;
  final String gstin;
  final bool consentGiven;
  final String? consentAt;
  final String notes;
  final int duePaise;
}

class InvoiceTemplate {
  const InvoiceTemplate({
    required this.id,
    required this.shopId,
    required this.name,
    required this.paperSize,
    required this.docType,
    required this.version,
    required this.isDefault,
    required this.config,
  });

  final String id;
  final String shopId;
  final String name;
  final String paperSize;
  final String docType;
  final int version;
  final bool isDefault;
  final Map<String, dynamic> config;

  String get theme => (config['theme'] as String?) ?? 'classic';
  String get orientation => (config['orientation'] as String?) ?? 'portrait';
  bool get isLandscape => orientation == 'landscape';
  String get headerTitle =>
      (config['header_title'] as String?) ?? 'TAX INVOICE';
  String get accentHex => (config['accent_color'] as String?) ?? '#0F6B4E';
  String get logoPosition => (config['logo_position'] as String?) ?? 'left';
  bool get showHsn => config['show_hsn'] as bool? ?? true;
  bool get showMrp => config['show_mrp'] as bool? ?? true;
  bool get showDiscount => config['show_discount'] as bool? ?? true;
  bool get showTaxSplit => config['show_tax_split'] as bool? ?? true;
  bool get showSignature => config['show_signature'] as bool? ?? true;
  bool get showUpiQr => config['show_upi_qr'] as bool? ?? true;
  bool get showBankDetails => config['show_bank_details'] as bool? ?? true;
  bool get showAmountWords => config['show_amount_words'] as bool? ?? true;
  bool get showTerms => config['show_terms'] as bool? ?? true;
}

class InvoiceItem {
  const InvoiceItem({
    required this.id,
    required this.productName,
    this.productId,
    this.hsnCode = '',
    this.unit = 'PCS',
    this.barcode = '',
    required this.qtyMilli,
    required this.mrpPaise,
    required this.costPricePaise,
    required this.unitPricePaise,
    this.discountType = DiscountType.amount,
    this.discountValue = 0,
    required this.discountPaise,
    required this.taxablePaise,
    required this.gstRateBps,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.lineTotalPaise,
  });

  final String id;
  final String? productId;
  final String productName;
  final String hsnCode;
  final String unit;
  final String barcode;
  final int qtyMilli;
  final int mrpPaise;
  final int costPricePaise;
  final int unitPricePaise;
  final DiscountType discountType;
  final int discountValue;
  final int discountPaise;
  final int taxablePaise;
  final int gstRateBps;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int lineTotalPaise;
}

class InvoiceItemEditDraft {
  const InvoiceItemEditDraft({
    this.productId,
    required this.productName,
    this.hsnCode = '',
    this.unit = 'PCS',
    this.barcode = '',
    required this.qtyMilli,
    this.mrpPaise = 0,
    this.costPricePaise = 0,
    required this.unitPricePaise,
    this.discountType = DiscountType.amount,
    this.discountValue = 0,
    this.gstRateBps = 0,
    this.taxInclusive = true,
  });

  final String? productId;
  final String productName;
  final String hsnCode;
  final String unit;
  final String barcode;
  final int qtyMilli;
  final int mrpPaise;
  final int costPricePaise;
  final int unitPricePaise;
  final DiscountType discountType;
  final int discountValue;
  final int gstRateBps;
  final bool taxInclusive;
}

class Invoice {
  const Invoice({
    required this.id,
    required this.shopId,
    required this.invoiceNumber,
    required this.invoiceSeq,
    required this.financialYear,
    required this.docMode,
    required this.supplyType,
    required this.placeOfSupply,
    required this.invoiceDate,
    this.customerId,
    required this.customerName,
    this.customerPhone = '',
    this.customerGstin = '',
    required this.subtotalPaise,
    required this.itemDiscountPaise,
    required this.billDiscountType,
    required this.billDiscountValue,
    required this.billDiscountPaise,
    required this.taxableTotalPaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.roundOffPaise,
    required this.grandTotalPaise,
    required this.paidPaise,
    required this.duePaise,
    required this.paymentStatus,
    required this.status,
    this.cancelReason = '',
    this.termsSnapshot = '',
    this.notes = '',
    this.templateId,
    this.templateVersion = 1,
    this.templateSnapshot = const {},
    this.items = const [],
  });

  final String id;
  final String shopId;
  final String invoiceNumber;
  final int invoiceSeq;
  final String financialYear;
  final DocMode docMode;
  final SupplyType supplyType;
  final String placeOfSupply;
  final String invoiceDate;
  final String? customerId;
  final String customerName;
  final String customerPhone;
  final String customerGstin;
  final int subtotalPaise;
  final int itemDiscountPaise;
  final DiscountType billDiscountType;
  final int billDiscountValue;
  final int billDiscountPaise;
  final int taxableTotalPaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int roundOffPaise;
  final int grandTotalPaise;
  final int paidPaise;
  final int duePaise;
  final String paymentStatus;
  final InvoiceStatus status;
  final String cancelReason;
  final String termsSnapshot;
  final String notes;
  final String? templateId;
  final int templateVersion;
  final Map<String, dynamic> templateSnapshot;
  final List<InvoiceItem> items;
}

class InvoicePaymentDraft {
  const InvoicePaymentDraft({
    required this.paymentDate,
    required this.method,
    required this.amountPaise,
    this.referenceNo = '',
  });

  final String paymentDate;
  final PaymentMethod method;
  final int amountPaise;
  final String referenceNo;
}

class CartLineDraft {
  const CartLineDraft({
    required this.product,
    required this.qtyMilli,
    this.discountType = DiscountType.amount,
    this.discountValue = 0,
    this.tag = '',
    this.description = '',
    this.unitPricePaiseOverride,
    this.gstRateBpsOverride,
    this.unitOverride,
    this.isCharge = false,
  });

  final Product product;
  final int qtyMilli;
  final DiscountType discountType;
  final int discountValue;
  final String tag;
  final String description;
  final int? unitPricePaiseOverride;
  final int? gstRateBpsOverride;
  final String? unitOverride;
  final bool isCharge;

  int get effectiveUnitPricePaise =>
      unitPricePaiseOverride ?? product.sellingPricePaise;
  int get effectiveGstRateBps => gstRateBpsOverride ?? product.gstRateBps;
  String get effectiveUnit => unitOverride ?? product.unit;

  CartLineDraft copyWith({
    int? qtyMilli,
    DiscountType? discountType,
    int? discountValue,
    String? tag,
    String? description,
    int? unitPricePaiseOverride,
    int? gstRateBpsOverride,
    String? unitOverride,
    bool? isCharge,
  }) => CartLineDraft(
    product: product,
    qtyMilli: qtyMilli ?? this.qtyMilli,
    discountType: discountType ?? this.discountType,
    discountValue: discountValue ?? this.discountValue,
    tag: tag ?? this.tag,
    description: description ?? this.description,
    unitPricePaiseOverride:
        unitPricePaiseOverride ?? this.unitPricePaiseOverride,
    gstRateBpsOverride: gstRateBpsOverride ?? this.gstRateBpsOverride,
    unitOverride: unitOverride ?? this.unitOverride,
    isCharge: isCharge ?? this.isCharge,
  );
}

class PurchaseDraftItem {
  const PurchaseDraftItem({
    required this.productId,
    required this.qtyMilli,
    required this.costPricePaise,
    required this.sellingPricePaise,
    required this.marginBps,
    required this.gstRateBps,
    this.hsnCode = '',
  });

  final String productId;
  final int qtyMilli;
  final int costPricePaise;
  final int sellingPricePaise;
  final int marginBps;
  final int gstRateBps;
  final String hsnCode;
}

class CreditNote {
  const CreditNote({
    required this.id,
    required this.noteNumber,
    required this.noteDate,
    required this.invoiceId,
    required this.reason,
    required this.totalPaise,
    required this.refundMethod,
  });

  final String id;
  final String noteNumber;
  final String noteDate;
  final String invoiceId;
  final String reason;
  final int totalPaise;
  final String refundMethod;
}

class DebitNote {
  const DebitNote({
    required this.id,
    required this.noteNumber,
    required this.noteDate,
    required this.partyName,
    required this.reason,
    required this.taxablePaise,
    required this.gstPaise,
    required this.totalPaise,
  });

  final String id;
  final String noteNumber;
  final String noteDate;
  final String partyName;
  final String reason;
  final int taxablePaise;
  final int gstPaise;
  final int totalPaise;
}

class DailyReport {
  const DailyReport({
    required this.date,
    required this.invoiceCount,
    required this.salesPaise,
    required this.collectedPaise,
    required this.duePaise,
    required this.creditNotesPaise,
    required this.debitNotesPaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
  });

  final String date;
  final int invoiceCount;
  final int salesPaise;
  final int collectedPaise;
  final int duePaise;
  final int creditNotesPaise;
  final int debitNotesPaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
}

class MonthlyReport {
  const MonthlyReport({
    required this.month,
    required this.invoiceCount,
    required this.salesPaise,
    required this.collectedPaise,
    required this.duePaise,
    required this.creditNotesPaise,
    required this.debitNotesPaise,
    required this.estimatedProfitPaise,
  });

  final String month;
  final int invoiceCount;
  final int salesPaise;
  final int collectedPaise;
  final int duePaise;
  final int creditNotesPaise;
  final int debitNotesPaise;
  final int estimatedProfitPaise;
}

class ProfitRow {
  const ProfitRow({
    required this.productName,
    required this.qtyMilli,
    required this.revenuePaise,
    required this.costPaise,
    required this.profitPaise,
  });

  final String productName;
  final int qtyMilli;
  final int revenuePaise;
  final int costPaise;
  final int profitPaise;
}

class BackupManifest {
  const BackupManifest({
    required this.appVersion,
    required this.schemaVersion,
    required this.createdAt,
    required this.deviceId,
    required this.fileCount,
    required this.uncompressedBytes,
  });

  final String appVersion;
  final int schemaVersion;
  final String createdAt;
  final String deviceId;
  final int fileCount;
  final int uncompressedBytes;

  Map<String, dynamic> toJson() => {
    'app_version': appVersion,
    'schema_version': schemaVersion,
    'created_at': createdAt,
    'device_id': deviceId,
    'file_count': fileCount,
    'uncompressed_bytes': uncompressedBytes,
  };
}

class Expense {
  const Expense({
    required this.id,
    required this.expenseDate,
    required this.category,
    required this.description,
    this.paidTo = '',
    this.paidBy = '',
    this.paymentRefNo = '',
    required this.amountPaise,
    required this.paymentMethod,
  });

  final String id;
  final String expenseDate;
  final String category;
  final String description;
  final String paidTo;
  final String paidBy;
  final String paymentRefNo;
  final int amountPaise;
  final PaymentMethod paymentMethod;
}

class Supplier {
  const Supplier({
    required this.id,
    required this.shopId,
    required this.name,
    this.phone = '',
    this.address = '',
    this.city = '',
    this.pinCode = '',
    this.country = 'India',
    this.email = '',
    this.stateCode = '09',
    this.gstin = '',
    this.panNo = '',
    this.contactPerson = '',
    this.contactNo = '',
    this.bankName = '',
    this.bankAccountNo = '',
    this.ifscCode = '',
    this.openingBalancePaise = 0,
    this.openingBalanceType = 'credit',
    this.notes = '',
    this.balancePayablePaise = 0,
    this.totalPurchasedPaise = 0,
    this.totalPaidPaise = 0,
  });

  final String id;
  final String shopId;
  final String name;
  final String phone;
  final String address;
  final String city;
  final String pinCode;
  final String country;
  final String email;
  final String stateCode;
  final String gstin;
  final String panNo;
  final String contactPerson;
  final String contactNo;
  final String bankName;
  final String bankAccountNo;
  final String ifscCode;
  final int openingBalancePaise;
  final String openingBalanceType;
  final String notes;
  final int balancePayablePaise;
  final int totalPurchasedPaise;
  final int totalPaidPaise;
}

class SupplierPayment {
  const SupplierPayment({
    required this.id,
    required this.supplierId,
    required this.supplierName,
    this.purchaseId,
    required this.paymentDate,
    required this.method,
    required this.amountPaise,
    this.referenceNo = '',
    this.notes = '',
  });

  final String id;
  final String supplierId;
  final String supplierName;
  final String? purchaseId;
  final String paymentDate;
  final PaymentMethod method;
  final int amountPaise;
  final String referenceNo;
  final String notes;
}

class PurchaseRecord {
  const PurchaseRecord({
    required this.id,
    required this.purchaseNumber,
    required this.purchaseDate,
    this.supplierId,
    required this.supplierName,
    this.supplierInvoiceNo = '',
    required this.totalPaise,
    required this.paidPaise,
    required this.duePaise,
    this.itemCount = 0,
    this.notes = '',
  });

  final String id;
  final String purchaseNumber;
  final String purchaseDate;
  final String? supplierId;
  final String supplierName;
  final String supplierInvoiceNo;
  final int totalPaise;
  final int paidPaise;
  final int duePaise;
  final int itemCount;
  final String notes;
}

class DocumentSequence {
  const DocumentSequence({
    required this.id,
    required this.docKey,
    required this.label,
    required this.prefix,
    required this.nextSeq,
    required this.formatPattern,
    required this.minDigits,
    required this.resetMonthly,
    this.lastResetYm = '',
  });

  final String id;
  final String docKey;
  final String label;
  final String prefix;
  final int nextSeq;
  final String formatPattern;
  final int minDigits;
  final bool resetMonthly;
  final String lastResetYm;
}

class CashBookEntry {
  const CashBookEntry({
    required this.date,
    required this.kind,
    required this.label,
    required this.method,
    required this.inPaise,
    required this.outPaise,
  });

  final String date;
  final String kind;
  final String label;
  final String method;
  final int inPaise;
  final int outPaise;
}

class TaxSummary {
  const TaxSummary({
    required this.outputCgstPaise,
    required this.outputSgstPaise,
    required this.outputIgstPaise,
    required this.inputGstPaise,
  });

  final int outputCgstPaise;
  final int outputSgstPaise;
  final int outputIgstPaise;
  final int inputGstPaise;

  int get outputTotalPaise =>
      outputCgstPaise + outputSgstPaise + outputIgstPaise;
  int get netPayablePaise => outputTotalPaise - inputGstPaise;
}

class AgingSummary {
  const AgingSummary({
    required this.bucket0to30Paise,
    required this.bucket31to60Paise,
    required this.bucket60PlusPaise,
    required this.count0to30,
    required this.count31to60,
    required this.count60Plus,
  });

  final int bucket0to30Paise;
  final int bucket31to60Paise;
  final int bucket60PlusPaise;
  final int count0to30;
  final int count31to60;
  final int count60Plus;
}

class PartySummaryRow {
  const PartySummaryRow({
    required this.partyName,
    required this.billCount,
    required this.totalPaise,
    required this.duePaise,
    this.profitPaise = 0,
  });

  final String partyName;
  final int billCount;
  final int totalPaise;
  final int duePaise;
  final int profitPaise;
}

class StockVelocityRow {
  const StockVelocityRow({
    required this.productId,
    required this.productName,
    required this.stockMilli,
    required this.soldMilli,
  });

  final String productId;
  final String productName;
  final int stockMilli;
  final int soldMilli;
}

class StockMovementRow {
  const StockMovementRow({
    required this.date,
    required this.productName,
    required this.movementType,
    required this.qtyDeltaMilli,
    required this.note,
  });

  final String date;
  final String productName;
  final String movementType;
  final int qtyDeltaMilli;
  final String note;
}

class DailySeriesPoint {
  const DailySeriesPoint({
    required this.date,
    required this.salesPaise,
    required this.purchasesPaise,
    required this.expensesPaise,
  });

  final String date;
  final int salesPaise;
  final int purchasesPaise;
  final int expensesPaise;
}

class TopProductRow {
  const TopProductRow({
    required this.productId,
    required this.name,
    required this.size,
    required this.unit,
    required this.qtyMilli,
    required this.revenuePaise,
    required this.stockMilli,
    required this.lowStockThreshold,
  });

  final String productId;
  final String name;
  final String size;
  final String unit;
  final int qtyMilli;
  final int revenuePaise;
  final int stockMilli;
  final int lowStockThreshold;
}

class DashboardSnapshot {
  const DashboardSnapshot({
    required this.rangeDays,
    required this.totalSalesPaise,
    required this.totalCollectedPaise,
    required this.totalPurchasesPaise,
    required this.totalExpensesPaise,
    required this.overdueTotalPaise,
    required this.overdueInvoiceCount,
    required this.overdueCustomerCount,
    required this.allInvoiceCount,
    required this.paidInvoiceCount,
    required this.partialInvoiceCount,
    required this.unpaidInvoiceCount,
    required this.series,
    this.prevSalesPaise = 0,
    this.prevPurchasesPaise = 0,
    this.prevExpensesPaise = 0,
    this.lowStockCount = 0,
    this.creditNoteCount = 0,
    this.topProducts = const [],
  });

  final int rangeDays;
  final int totalSalesPaise;
  final int totalCollectedPaise;
  final int totalPurchasesPaise;
  final int totalExpensesPaise;
  final int overdueTotalPaise;
  final int overdueInvoiceCount;
  final int overdueCustomerCount;
  final int allInvoiceCount;
  final int paidInvoiceCount;
  final int partialInvoiceCount;
  final int unpaidInvoiceCount;
  final List<DailySeriesPoint> series;
  final int prevSalesPaise;
  final int prevPurchasesPaise;
  final int prevExpensesPaise;
  final int lowStockCount;
  final int creditNoteCount;
  final List<TopProductRow> topProducts;
}
