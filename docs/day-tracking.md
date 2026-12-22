# Day In → Day Out location tracking (Bridge One app + ERP)

**Goal:** Employee app-e **Day In** dile sara din tar phone-er location save hobe. **Day Out** dile tracking bondho hobe. Master account ERP theke dekhte parbe employee kothay kothay gechhe (route, time, km).

**Status (2026-12-22):** ERP ar app duitar code-i lekha hoye gechhe. App compile hoy (`flutter analyze` clean, `flutter build apk --debug` OK). ERP typecheck pass kore. **Kintu ekhono shotti phone-e test kora hoyni**, ar live DB-te ekta-o tracking point nei. Tai app developer-er kaj holo niche-r code review kore, phone-e test kora, ar "Baki kaj" section-er jinish gulo kora.

---

## 1. ERP-te ja kora hoyechhe (repo: `Bridge-one-erp/frontend`)

### 1.1 Notun table: `rtm_location_pings`

Migration `prisma/migrations/20261222120000_rtm_location_pings/migration.sql`. **Live Neon DB-te already apply kora** (`prisma migrate deploy`). Prisma model: `RtmLocationPing` (`prisma/schema.prisma`, `RtmVisit`-er thik niche).

| Column | Type | Mane |
|---|---|---|
| `id` | UUID, PK | App `gen_random_uuid()` diye dey |
| `businessUnitId` | UUID, FK → `business_units` | Employee-r office-er business unit |
| `employeeId` | UUID, FK → `employees` (cascade) | Ke |
| `recordedAt` | timestamptz(3) | Phone kokhon fix niyechhe (UTC) |
| `latitude`, `longitude` | decimal(10,7) | Location |
| `accuracyM` | int, null hote pare | GPS accuracy, meter |
| `speedMps` | decimal(7,2), null hote pare | Speed, meter/second |
| `createdAt` | timestamptz, default now() | DB-te kokhon dhukechhe |

Index: `(employeeId, recordedAt)`.

Day In / Day Out ager motoi `rtm_visits` table-e `CHECK_IN` / `CHECK_OUT` row hisebe thake. Notun table-e sudhu majher tracking point.

### 1.2 ERP page-e ja dekhabe

File: `src/features/rtm/server/field.service.ts`, `src/features/rtm/views/field.tsx`.

- **RTM › Employee Tracking › (row-er 👁 "View day")**: dialog-e ekta tarikh bechhe nile:
  - **Route map** (OpenStreetMap / Leaflet, `RouteMap` component). Day In, visit, Day Out ar majher tracking point, shob time onujayi jora. Playback (play/pause, speed) ache.
  - **Distance** (mot km, point theke point haversine) ar **Tracking points** (koto ping save hoyechhe).
  - API: `GET /api/rtm/employee-tracking?date=YYYY-MM-DD&employeeId=…`. Response-e notun field `path` (RoutePoint[]: `kind` `CHECK_IN` / `VISIT` / `CHECK_OUT` / `TRACK`), `trackPoints`, `totalKm`.
- **Area Wise tab-er map ar "Last Update Location" column**: employee-r shesh location. Visit-er cheye notun ping thakle ping-tai dekhay (`employeeLastActivity`).

Map OpenStreetMap, kono API key ba billing lagbe na.

---

## 2. App-e ja kora hoyechhe (repo: `F:\Bridge One`)

> Ei file gulo commit kora hoyni. `field_day.dart`, `attendance_view.dart`, `database.dart`-e age thekei onno uncommitted kaj chhilo; tracking-er change gulo choto ar niche likha.

### 2.1 Notun package
`pubspec.yaml`: `flutter_background_service: ^5.1.0` (Android-e alada foreground service-e Dart chalay, app swipe kore dileo chole: `stopWithTask="false"`).

### 2.2 Notun file: `lib/attendance/day_tracking.dart`

`DayTracking` class:

- `DayTracking.sync(Database db, FieldDay day)`: aajker attendance dekhe tracking chalu ba bondho kore. Day In ache ar Day Out nei → `start`, na hole → `stop`.
- `start(db, employeeId)`:
  - Sudhu Android-e. Location permission `whileInUse` ba `always` na thakle kichu kore na.
  - Secure storage-e (`flutter_secure_storage`, key `day_tracking`) rakhe: `{url: DB link, employeeId, day: aajker Dhaka tarikh}`. Background isolate eta pore nijer DB connection khole.
  - Service configure kore chalu kore: foreground mode, notification "Bridge One · Tracking on", id `7311`, type `AndroidForegroundType.location`, `autoStart: false`, `autoStartOnBoot: false`.
- `stop()`: storage muche service-ke `stop` event pathay.

Background isolate (`_onStart`), **protি 5 minute-e** (`DayTracking.interval`) ekta `tick`:
1. Tarikh bodle gele (Dhaka rat 12-ta) → bondho.
2. `rtm_visits`-e aajker `CHECK_OUT` ache kina dekhe. Thakle bondho. Mane Day Out app ba ERP je kono jayga theke dileo tracking thambe. Net na thakle ei check bad diye tracking chalu rakhe.
3. `Geolocator.getCurrentPosition` (high accuracy, 60s timeout). **Mock location hole save kore na.**
4. Point ekta `pending` list-e dhuke, tarpor list-er shob point insert kore:
   ```sql
   INSERT INTO rtm_location_pings (id, "businessUnitId", "employeeId", "recordedAt", latitude, longitude, "accuracyM", "speedMps")
   SELECT gen_random_uuid(), o."businessUnitId", e.id, @at, @lat, @lng, @accuracy, @speed
     FROM employees e JOIN offices o ON o.id = e."officeId"
    WHERE e.id = @employee
   ```
   Net na thakle point gulo phone-er storage-e thake (secure storage, key `day_tracking.pending`, max 300 ≈ 1 din; purono gulo age bad jay), porer tick-e pathay. Service bondho hoye geleo point harabe na: service abar chalu hole pathay, ar Day Out-er por service na thakle app khulle (`DayTracking.sync`) pathay. Day Out-e service bondho howar age ekbar pathanor chesta kore. Test: `test/day_tracking_test.dart`.
5. Notification update: "Location saved at 10:35 AM. Stops at Day Out." ba "Offline: N location(s) waiting to be saved."

**Sign-out korle tracking bondho hoy na** (ichchha kore, jate sign-out kore tracking edano na jay). Sudhu Day Out ba din shesh hole bondho hoy.

### 2.3 Onno file-e choto change
- `lib/attendance/field_day.dart`: `FieldDay`-e notun field `employeeId` (`j['employee']['id']` theke).
- `lib/core/database.dart`: `String get url => _url;` (background isolate-er jonno).
- `lib/attendance/attendance_view.dart`: `_load()` ar `_punch()` shesh hole `unawaited(DayTracking.sync(widget.auth.db, day))`. Mane Attendance screen khulle ba Day In/Out dile tracking ager obostha-y mile jay.
- `android/app/src/main/AndroidManifest.xml`:
  - `xmlns:tools` add.
  - Permission: `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_LOCATION`, `WAKE_LOCK`.
  - Service override: `id.flutter.flutter_background_service.BackgroundService`, `android:foregroundServiceType="location"`, `android:exported="false"` (`tools:replace="android:exported"`). Merged manifest-e check kora hoyechhe.

---

## 3. App developer-er baki kaj

### 3.1 Phone-e test (shobar age)
1. `flutter build apk` kore ekta Android phone-e install korun (Android 13 ba 14 hole bhalo).
2. Field employee-r login diye **Attendance** → **Day In**.
3. Check: notification bar-e "Bridge One · Tracking on" ashe kina.
4. App swipe kore bondho korun, 15–20 minute ghurun.
5. DB-te check:
   ```sql
   SELECT "recordedAt", latitude, longitude, "accuracyM" FROM rtm_location_pings
    WHERE "employeeId" = '<employee id>' ORDER BY "recordedAt" DESC LIMIT 20;
   ```
   Protি ~5 minute-e ekta row thaka uchit.
6. ERP: RTM › Employee Tracking → oi employee-r 👁 → aajker tarikh → map-e route ashe kina.
7. **Day Out** din → notification chole jay kina, ar notun row aar ashe na kina.
8. Net off kore 10 minute → net on: jomano point gulo ashe kina (notification-e "Offline: N" dekhay kina).
9. ERP theke Day Out dile (app bondho obosthay) porer 5 minute-er moddhe tracking thame kina.

### 3.2 Ja ekhono banano hoyni (dorkar hole korun)
Nicher 4 ta ekhon kora hoyechhe (2026-12-22):
- ~~Phone restart~~ **Done:** app khulle Home (`HomeScreen` → `_syncTracking`) Android-e `FieldDayApi.today()` kore `DayTracking.sync` dake. Restart-er por app ekbar khullei tracking abar chalu; kalker din bhule thakle bondho. Boot-e app na khule nije chalu hoy na (tar jonno "Allow all the time" lagbe).
- ~~Battery optimization~~ **Done:** Day In-er por app battery optimization-e thakle "Keep tracking on" dialog → Allow dile system prompt (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`; na hole settings list). Kotlin channel `bridge_one/battery` (`MainActivity.kt`), Dart `lib/core/battery.dart`. Play Store-e ei permission-er karon dite hote pare.
- ~~Location permission message~~ **Done:** `DayTracking.start/sync` ekhon `TrackingState` (on / off / noPermission / unsupported) ferot dey. Day In-er por `noPermission` hole snackbar + "Settings" button.
- ~~Offline point harano~~ **Done:** jomano point gulo memory-r bodole phone-er storage-e (upore 2.2 dekhun).
- ~~Notification permission~~ **Done:** Day In-er por tracking `on` hole, notification allowed na thakle `Reminders.instance.allow()` prompt.
- **iPhone:** kichu banano hoyni. iOS-e background location-er jonno `UIBackgroundModes: location` ar alada setup lagbe.
- **Play Store:** Play Console-e "foreground service: location" use-er karon (video soho) declare korte hobe.
- **Interval:** ekhon 5 minute (`DayTracking.interval`). Bodlate oi constant bodlan. Kom korle battery beshi khabe.

### 3.3 Ja bodlano jabe na (ERP-r sathe mil rakhte)
- Table ar column-er naam (`rtm_location_pings`, camelCase quoted column). Schema bodlate hole ERP-te Prisma migration diye korte hobe, app theke `ALTER TABLE` na.
- `recordedAt` UTC-te pathan. ERP Dhaka din (+06:00) hisebe filter kore.
- `businessUnitId` employee-r office theke ashe. ERP sudhu user-er business unit-er point dekhay.
