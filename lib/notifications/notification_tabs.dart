/// Which tab of the Notifications page a notification belongs to (pure Dart: the push
/// sender on the server uses it too).
library;

/// user_notifications kinds about applications that go through approval.
const approvalKinds = {'leave', 'movement', 'attendance'};

/// Approval sources of stock documents (the Stock tab).
const stockSources = {'stock-adjustment', 'transfer-request', 'store-requisition', 'item-conversion', 'rtm-stock-transfer', 'rtm-stock-adjustment', 'goods-receipt'};

/// The tab of a user_notifications row.
String tabOfKind(String kind) => approvalKinds.contains(kind) ? 'approvals' : 'system';

/// The tab of a document waiting for approval.
String tabOfSource(String sourceId) => stockSources.contains(sourceId) ? 'stock' : 'approvals';
