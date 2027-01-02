/// Abstract repository contracts so v1 SQLite can later pair with a cloud API.
library;

import '../core/product_import.dart';
import '../core/tax_calculator.dart';
import 'entities.dart';

abstract interface class AuthRepository {
  Future<bool> hasAnyUser();
  Future<AppUser> registerInitialAdmin({
    required String shopName,
    required String username,
    required String fullName,
    required String password,
    String stateCode = '09',
  });
  Future<AppUser> login({required String username, required String password});
  Future<List<AppUser>> listUsers();
  Future<AppUser> createUser({
    required AppUser actor,
    required String username,
    required String fullName,
    required UserRole role,
    required String password,
  });
  Future<void> deactivateUser({required AppUser actor, required String userId});
}

abstract interface class ShopRepository {
  Future<Shop> getShop();
  Future<Shop> updateShop({required AppUser actor, required Shop shop});
  Future<String?> getSetting(String key);
  Future<void> setSetting(String key, String value);
}

abstract interface class TemplateRepository {
  Future<List<InvoiceTemplate>> listTemplates();
  Future<void> saveTemplateConfig({
    required AppUser actor,
    required String templateId,
    required Map<String, dynamic> config,
    required bool setDefault,
  });
}

abstract interface class ProductRepository {
  Future<List<ProductGroup>> listProductGroups();
  Future<ProductGroup> createProductGroup({
    required AppUser actor,
    required String groupName,
    required String hsnCode,
    required int defaultGstRateBps,
  });
  Future<String> generateNextBarcode(String hsnCode);
  Future<List<Product>> listProducts({String query = ''});
  Future<Product?> findByBarcode(String barcode);
  Future<Product> upsertProduct({
    required AppUser actor,
    required Product product,
    int openingStockMilli = 0,
  });
  Future<ProductImportSummary> previewProductImport({
    required ProductImportSheet sheet,
    bool updateExisting = true,
  });
  Future<ProductImportResult> importProductsBatch({
    required AppUser actor,
    required ProductImportSheet sheet,
    bool updateExisting = true,
  });
  Future<void> recordPurchase({
    required AppUser actor,
    String? supplierId,
    required String supplierName,
    required String supplierInvoiceNo,
    required List<PurchaseDraftItem> items,
    int paidPaise = 0,
    PaymentMethod paymentMethod = PaymentMethod.cash,
    String referenceNo = '',
    String? purchaseDate,
    String notes = '',
  });
  Future<List<PurchaseRecord>> listPurchases({
    String query = '',
    int limit = 100,
  });
  Future<void> adjustStock({
    required AppUser actor,
    required String productId,
    required int qtyDeltaMilli,
    required String note,
  });
}

abstract interface class SupplierRepository {
  Future<List<Supplier>> listSuppliers({String query = ''});
  Future<Supplier> upsertSupplier({
    required AppUser actor,
    required Supplier supplier,
  });
  Future<SupplierPayment> recordSupplierPayment({
    required AppUser actor,
    required String supplierId,
    String? purchaseId,
    required int amountPaise,
    required PaymentMethod method,
    String referenceNo = '',
    String notes = '',
    String? paymentDate,
  });
  Future<List<SupplierPayment>> listSupplierPayments({
    String? supplierId,
    int limit = 100,
  });
}

abstract interface class SequenceRepository {
  Future<List<DocumentSequence>> listDocumentSequences();
  Future<void> saveDocumentSequence({
    required AppUser actor,
    required DocumentSequence sequence,
  });
}

abstract interface class CustomerRepository {
  Future<List<Customer>> listCustomers({String query = ''});
  Future<Customer> upsertCustomer(Customer customer);
  Future<void> recordPayment({
    required AppUser actor,
    required String customerId,
    String? invoiceId,
    required int amountPaise,
    required PaymentMethod method,
    String referenceNo = '',
    String notes = '',
  });
  Future<void> anonymizeCustomer({
    required AppUser actor,
    required String customerId,
  });
}

abstract interface class BillingRepository {
  Future<Invoice> saveInvoice({
    required AppUser actor,
    required List<CartLineDraft> cart,
    required DocMode docMode,
    required SupplyType supplyType,
    String placeOfSupply,
    String? invoiceDate,
    String? customInvoiceNumber,
    Customer? customer,
    String? customerNameOverride,
    String? customerPhoneOverride,
    String? customerGstinOverride,
    DiscountType billDiscountType = DiscountType.amount,
    int billDiscountValue = 0,
    int paidPaise = 0,
    PaymentMethod paymentMethod = PaymentMethod.cash,
    List<InvoicePaymentDraft> payments = const [],
    String referenceNo = '',
    String? termsOverride,
    String notes = '',
    InvoiceTemplate? template,
  });
  Future<List<Invoice>> listInvoices({String query = '', int limit = 100});
  Future<Invoice?> getInvoiceById(String invoiceId);
  Future<bool> canRewindInvoiceSequence(String invoiceId);
  Future<void> cancelInvoice({
    required AppUser actor,
    required String invoiceId,
    required String reason,
    bool rewindSequence = false,
  });
  Future<String> rewindCancelledInvoiceSequence({
    required AppUser actor,
    required String invoiceId,
  });
  Future<Invoice> updateInvoice({
    required AppUser actor,
    required String invoiceId,
    required List<InvoiceItemEditDraft> items,
    required SupplyType supplyType,
    required String placeOfSupply,
    required String invoiceDate,
    String? customerId,
    required String customerName,
    String customerPhone = '',
    String customerGstin = '',
    DiscountType billDiscountType = DiscountType.amount,
    int billDiscountValue = 0,
    required int paidPaise,
    String notes = '',
  });
  Future<CreditNote> issueCreditNote({
    required AppUser actor,
    required String invoiceId,
    required String reason,
    required int totalPaise,
    required String refundMethod,
    bool restoreStock = true,
  });
  Future<DebitNote> issueDebitNote({
    required AppUser actor,
    required String partyName,
    required String reason,
    required int taxablePaise,
    required int gstPaise,
  });
  Future<List<CreditNote>> listCreditNotes();
  Future<List<DebitNote>> listDebitNotes();
}

abstract interface class ReportRepository {
  Future<DailyReport> getDailyReport(String isoDate);
  Future<MonthlyReport> getMonthlyReport(String yearMonth);
  Future<List<ProfitRow>> getProfitReport({
    required String fromDate,
    required String toDate,
  });
  Future<String> exportGstr1Csv({
    required String fromDate,
    required String toDate,
  });
  Future<void> vacuum();
  Future<Expense> addExpense({
    required AppUser actor,
    required String category,
    required String description,
    String paidTo = '',
    String paidBy = '',
    String paymentRefNo = '',
    required int amountPaise,
    required PaymentMethod paymentMethod,
    String? expenseDate,
  });
  Future<List<Expense>> listExpenses({int limit = 50});
  Future<DashboardSnapshot> getDashboardSnapshot({int days = 7});
  Future<List<CashBookEntry>> getCashBook({
    required String fromDate,
    required String toDate,
  });
  Future<TaxSummary> getTaxSummary({
    required String fromDate,
    required String toDate,
  });
  Future<AgingSummary> getSalesAging();
  Future<AgingSummary> getPurchaseAging();
  Future<List<PartySummaryRow>> getCustomerSummary({
    required String fromDate,
    required String toDate,
  });
  Future<List<PartySummaryRow>> getSupplierSummary({
    required String fromDate,
    required String toDate,
  });
  Future<List<StockVelocityRow>> getStockVelocity({int days = 30});
  Future<List<StockMovementRow>> listStockMovements({
    String? productId,
    int limit = 100,
  });
  Future<String> exportPurchasesCsv({
    required String fromDate,
    required String toDate,
  });
}
