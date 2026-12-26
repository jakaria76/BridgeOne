# Bridge One

The mobile app of **Bridge One ERP**, for the people of Mariners Group. Office staff, managers and
field sales teams use it to do their ERP work from the phone: attendance, sales, purchase, stock,
retail orders, approvals and reports.

The app and the ERP website use **the same PostgreSQL database**. What is saved in the app shows on
the website at once, and the other way round.

| | |
|---|---|
| Version | 1.0.0 |
| Platforms | Android, iOS |
| Built with | Flutter 3.47, Dart 3.13 |
| Database | PostgreSQL on Neon, shared with the ERP |
| Files and photos | Cloudinary, shared with the ERP |
| App ID (Android) | `com.marinersgroup.bridge_one` |

## Contents

- [What the app does](#what-the-app-does)
- [How it works](#how-it-works)
- [Getting started](#getting-started)
- [Building the app](#building-the-app)
- [Project structure](#project-structure)
- [Rules to know](#rules-to-know)
- [Testing](#testing)
- [Adding a page](#adding-a-page)
- [Not finished yet](#not-finished-yet)
- [Problems and fixes](#problems-and-fixes)

## What the app does

### Purchase
| Page | Use |
|---|---|
| Purchase Requisition | Ask for items to buy |
| Purchase Order | Orders placed with suppliers |
| Purchase Receive | Goods received against purchase orders |
| Purchase Return | Goods sent back to suppliers |
| Purchase Payment | Due list and payments to suppliers |

### Sales
| Page | Use |
|---|---|
| Sales Dashboard | Sales, collections and dues at a glance |
| Sales Quotation | Price offers to customers |
| Sales Order | Customer orders, with credit checks |
| Sales Delivery | Deliveries, direct or against an order |
| Sales Return | Goods returned by customers |
| Sales Collection | Money collected against dues, and bills |
| Advance Collection | Money taken in advance |
| Sales Target | Targets and how much is achieved |
| Product Gallery | Products with pictures and prices |
| Item List | Items that can be sold |
| Sales Report, Sales Analytics | Reports by customer, item and period |

### Account
Accounts Dashboard, Daily Summary Report, Expense & Advance, Customer Due and Sales Ageing.

### Inventory
| Page | Use |
|---|---|
| Inventory Dashboard | Stock and movements at a glance |
| Inventory Report, Transfer Report | Stock, movement and transfer reports |
| Purchase Receive | Purchases received into a warehouse |
| Item Master | Create and edit items |
| Transfer Request, Transfer | Ask for stock and move it between warehouses |
| Store Requisition, Store Issue | Ask for items from the store and issue them |
| Gate In Out | Goods and visitors passing the gate |
| Stock Adjustment | Stock corrected after a count, damage or expiry |

### HR
Attendance, Daily Attendance, Attendance Calendar, Remote Attendance (Day In and Day Out with GPS),
Leave Application, Movement Application, Employee Directory, Visit Tracker, Notice Board,
Location & Device, HR & Payroll, My Profile, and Holidays & Policy.

### Route to Market (RTM)
Outlet Setup, Retail Order, Retail Delivery and Retail Collection.

### Approvals
Multi-layer approvals: waiting documents of Purchase, Sales, Inventory, Assets, Production,
Accounts, HR & Payroll and RTM in one place. A document goes from stage to stage, each with its own
approver, and can be opened in full before it is approved or rejected.

### Configuration: Team Access
- **People:** who can sign in, their groups, pages, branches, offices and warehouses
- **New user:** a new person, or a login for an employee who has none
- **Permission groups:** ready-made access for people who do the same job
- Every module lists all of the ERP's pages (`lib/access/app_pages.dart`); those the app does not have say "Only on the website"
- A login sees only the modules it has a permission in; HR comes with My Workspace, which the ERP gives to everyone: deny it and HR, Day In included, is gone
- View opens a page; Create, Edit, Delete and Approve are each checked again when something is saved, with the action the ERP's API asks for
- **Roles:** who has a role and which reports they can open
- **Business setup:** which modules each branch uses

### Reports
All Reports: the reports of the modules in one place.

### Settings
Text size, reduced motion, start page, pinned functions, default branch, company profile,
notifications, attendance reminders, app lock (PIN, fingerprint or face), screenshot blocking,
sign-in activity, active sessions, change password, connection test and support details.

## How it works

```
   Bridge One app (Flutter)          Bridge One ERP (Next.js, Prisma)
             |                                     |
             |            SQL over TLS             |
             +---------------> PostgreSQL <--------+
             |                  (Neon)             |
             +---------------> Cloudinary <--------+
                             photos and files
```

- The app reads and writes the database **directly**; there is no API server between them.
- The business rules are written twice: in TypeScript in the ERP and in Dart here. **When a rule
  changes in the ERP, change it here too.**
- The database tables belong to the ERP. The app has no migrations; change the schema in the ERP
  project, with Prisma.
- The app keeps one database connection. It opens on first use and opens again when the network
  comes back.
- Anything that saves more than one row runs in a transaction, so all of it is saved or none.

## Getting started

### You need
- [Flutter](https://docs.flutter.dev/get-started/install) stable with Dart 3.13.5 or newer
- Android Studio with the Android SDK and Java 17; for iOS, a Mac with Xcode
- The database link and the Cloudinary names, from the ERP's administrator

### 1. Get the code
```bash
git clone https://github.com/jakaria76/BridgeOne.git
cd BridgeOne
flutter pub get
```

### 2. Add the settings file
Copy the example to `.env` in the project folder and fill it in:

```bash
cp .env.example .env
```

| Name | What it is | Needed |
|---|---|---|
| `DATABASE_URL` | The ERP's PostgreSQL link | Yes |
| `CLOUDINARY_CLOUD_NAME` | The ERP's Cloudinary cloud name | For photos and files |
| `CLOUDINARY_UPLOAD_PRESET` | An **unsigned** upload preset | For photos and files |
| `CLOUDINARY_FOLDER` | The ERP's folder, normally `bridgeone` | For photos and files |
| `ERP_PUBLIC_URL` | The ERP website's address | For item pictures |

> **Secret.** Never commit `.env` or send it to anyone; git already ignores it. Builds read it
> with `--dart-define-from-file=.env`, which compiles the values into that APK, so share the APK
> only with people who should have it. An app bundle (AAB) for Google Play refuses to build with
> the database link in it. Never put the Cloudinary API secret in this file.

### 3. Check the link and run
```bash
dart run tool/db_check.dart   # does the database answer?
flutter run --dart-define-from-file=.env
```
(VS Code's "Bridge One" launch passes the file for you.)

Sign in with the mobile number and password of an ERP login.

A single value can also be given on its own; it then wins over the file:
```bash
flutter run --dart-define-from-file=.env --dart-define=DATABASE_URL=postgresql://...
```

## Building the app

```bash
flutter build apk --release --dart-define-from-file=.env   # build/app/outputs/flutter-apk/app-release.apk
flutter build appbundle --release  # for the Play Store: never with .env (the build refuses the database link)
flutter build ipa --release        # iOS, on a Mac
```

Before a release:
1. Raise `version:` in `pubspec.yaml` and `AppConfig.version` in `lib/core/config.dart` together.
2. Run `flutter analyze` and `flutter test`.
3. For the Play Store, set up your own signing key in `android/app/build.gradle.kts`. Release
   builds use the debug key now.

### Phone permissions
| Permission | Why |
|---|---|
| Location | Day In and Day Out, visits, and saving an outlet's place |
| Camera, photos | Selfies, profile photos, pictures and scanning |
| Fingerprint or face | Opening App Lock |
| Notifications, alarms | Attendance reminders |

## Project structure

```
lib/
  main.dart         start of the app
  core/             database, settings, theme, passwords, Cloudinary, device and money helpers
  auth/             sign in and sign out
  screens/          splash, login, home, sidebar menu, All Reports
  widgets/          logo loader, secure keyboard
  access/           Team Access
  accounts/         accounts dashboard, daily summary, expense and advance
  approvals/        multi-layer approvals
  attendance/       attendance, calendar, Day In and Day Out
  hr/               leave, movement, notices, directory, visits, payroll and more
  inventory/        stock, transfers, requisitions, issue, gate, adjustment
  items/            Item Master and Item List
  notifications/    notifications
  profile/          My Profile and change password
  purchase/         requisition, order, receive, return, payment
  rtm/              outlets, retail order, delivery, collection
  sales/            quotation to collection, reports, analytics
  security/         App Lock
  settings/         Settings, company profile, reminders, sign-in activity
test/               automatic tests; they need no database
tool/               checks against the real database
.env                the database link and the rest (ignored by git; .env.example has the names)
assets/brand/       logo
```

Most features have two kinds of file:

- `*_api.dart`: the SQL and the business rules. No Flutter imports, so `tool/` can run it from the
  command line.
- `*_screen.dart`: what the user sees.

### Main packages
| Package | Use |
|---|---|
| `postgres` | Database |
| `pointycastle` | Argon2id passwords, as the ERP stores them |
| `flutter_secure_storage` | The saved login |
| `geolocator`, `flutter_map`, `geocoding` | GPS, maps and addresses |
| `image_picker`, `file_picker` | Photos and files |
| `mobile_scanner`, `google_mlkit_text_recognition` | Scanning codes and reading text from pictures |
| `pdf`, `printing`, `share_plus` | PDF, print and share |
| `local_auth` | Fingerprint and face |
| `flutter_local_notifications` | Reminders |

## Rules to know

**Sign-in**
- A login lasts 12 hours, also offline; then the app asks for the password again.
- Inactive and suspended logins, and logins without ERP access, cannot sign in.
- Changing the password signs the login out on other phones.
- An employee with a registered phone can sign in only on that phone.

**Permissions**
- Each page has View, Create, Edit, Delete, Approve and Manage.
- A person gets everything their groups give. Their own changes win over the groups.
- A master user can do everything.
- Others can give only what they have themselves, and cannot change a master or themselves.
- A person with no branch set is not limited: they see every branch.

**Attendance**
- Day In and Day Out work only from the employee's approved phone.
- The ERP's attendance settings decide the place, the radius, the GPS accuracy and selfies.
- Times are Bangladesh time (UTC+6).

**Retail orders**
- The phone must be within 50 metres of the outlet's saved place.

**App Lock**
- After 5 wrong PINs each try has to wait. After 10 the login ends.

## Testing

```bash
flutter analyze
flutter test                         # everything
flutter test test/access_test.dart   # one file
```

Tests use `test/fake_db.dart`, not the real database.

### Checks on the real database
The files in `tool/` check the SQL against the live data:

| File name | What it does |
|---|---|
| `*_check.dart` | Reads, and compares figures. A few also save sample rows, which are rolled back |
| `*_rollback.dart` | Saves for real inside a transaction, then **always rolls back** |
| `db_schema.dart`, `db_peek.dart` | Lists tables and columns, or runs read-only queries |
| `gen_access_pages.js` | Rewrites the Team Access page list from the ERP |

```bash
dart run tool/transfer_rollback.dart <mobile number of a login>
```

> This is the company's live database. Never write test rows to it outside a transaction that is
> rolled back.

### When the ERP gets new pages
```bash
node tool/gen_access_pages.js <path to the ERP's frontend folder>
```

## Adding a page

1. Read how the ERP does it: the service, its validation and its permissions.
2. Write the SQL and rules in `lib/<module>/<name>_api.dart`, without Flutter imports.
3. Write the page in `lib/<module>/<name>_screen.dart`. Show `LogoLoader` while loading, never a
   spinner, and take colours from `AppColors`. The app has a light theme only.
4. Add it to `lib/screens/erp_menu.dart` and open it from `lib/screens/home_screen.dart`.
5. Add a test in `test/` and a check in `tool/`.

### Git
Work on a branch, not on `main`:
```bash
git checkout -b feature/<name>
git add <files>
git commit -m "What changed"
git push -u origin feature/<name>
```
Then open a Pull Request to `main`. Look at `git status` before each commit, so no secret or
customer data goes with it.

## Not finished yet

- **RTM Dashboard** and **Customer Profile** are in the menu but open a "coming soon" page.
- Saving in the app does not start the ERP's posting to the general ledger.
- Six older tests fail because the pages changed after they were written: five in
  `test/widget_test.dart` and one in `test/profile_test.dart`.

## Problems and fixes

| Problem | Fix |
|---|---|
| "The app was built without the database link" | Add `.env` and run with `--dart-define-from-file=.env`; stop the app and run it again, hot reload is not enough |
| "Cannot reach the database" | Check the internet, then run `dart run tool/db_check.dart` |
| Item pictures do not show | Set `ERP_PUBLIC_URL` in `.env` |
| Photos do not upload | Check the Cloudinary names, and that the preset is unsigned |
| Cannot sign in on a new phone | The login is registered to another phone: ask the approver to revoke that one first |
| Cannot give Day In | Register the phone in HR › Location & Device and have it approved |
| Reminders come late | Settings › Attendance reminders › allow exact time |
| Build fails after an update | `flutter clean`, `flutter pub get`, then build again |

## Ownership

Private software of Mariners Group. Not for use outside the company without permission.
