import '../core/database.dart';
import '../sales/sales_access.dart';

/// The ERP's My Workspace pages that open the app's HR pages. Every login has them by default, as
/// in the ERP; a Deny takes one away.
const attendancePages = ['/employee/attendance'];
const leavePages = ['/employee/leave/apply', '/employee/leave/history', '/employee/leave'];

/// Directory, notices and holidays have no page of their own in the ERP: they come with My Dashboard.
const workspacePages = ['/employee/dashboard'];

/// Why this login may not use [title], which any of [pages] opens, or null when it may.
Future<String?> workspaceRefusal(Database db, String userId, List<String> pages, String title) async {
  final access = SalesAccess(db, userId: userId);
  if ((await access.actionsOn(pages)).values.any((a) => a.contains('view'))) return null;
  // The master has everything; only asked when something was denied.
  if (await access.may(pages.first, 'view')) return null;
  return 'You do not have access to $title. Ask your administrator for it.';
}

/// HR who handle everyone's leave and movement: Approve on either page (leave-movement.service.ts `managesLeave`).
const manageLeavePages = ['/hrm/self-service/leave-movement', '/hrm/governance/pending-approval'];
