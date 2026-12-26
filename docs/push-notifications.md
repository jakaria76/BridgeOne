# Push notifications (Firebase)

**Goal:** phone e push notification ashbe, kintu protita shudhu tar kache jar dorkar. SR, TSM, manager, HR: kar kache ki jabe, seta tar nijer permission ar approval stage thik kore.

**Status (2026-12-22):** app ar sender er code lekha. Test (`test/push_sender_test.dart`) pass kore. **Kintu ekhono Firebase project nei, tai asol phone e push pathano hoyni.** Niche "Setup" er kaj gulo baki.

---

## 1. Kake ki jay

Sender (`bin/push_sender.dart`) proti minute, jeshob login er app kono phone e sign in kora ase, tader jonno dekhe:

| Ki | Kar kache | Kotha theke |
|---|---|---|
| **Nijer notification**: leave, movement, attendance, payslip, calendar, general | Shudhu jar `user_notifications` row | ERP ar app ja likhe. Leave/movement er approver ke "to approve" notification-o eikhane ashe. |
| **Approval opekkha**: PO, requisition, sales order, journal, expense, outlet, stock ityadi (~30 dhoron) | Shudhu jar **turn** ekhon: tar Approvals page er **Private** list e ja dekhay (`ApprovalApi.list(ApprovalView.private)`, app er hubohu code) | Pipeline, stage, SEQUENTIAL/ANY, business unit, Approve permission: shob app er niyome |
| **Notice** | Shudhu oi office er (ba shob office er notice hole shobar) | Notice Board (`NoticeApi`) |

- Leave ar movement er approval push alada kore jay na, karon tader approver ra already "to approve" notification pay. Na hole ek ghotonay duita push jeto.
- Porer stage e gele porer approver pay. Ek stage er jonno ek login ekbar-i pay.
- Settings › Notifications e je dhoron bondho (Waiting for my approval, Leave, … Notice board), oi phone e seta jay na.
- **Purono jinish jay na:** login prothom je shomoy push er jonno register hoy, tar ager notification jay na. Tokhon ja opekkhay chhilo (approval, notice) "seeded" hisebe dhora hoy, push hoy na.

## 2. Ki ki kora hoyeche

**App:**
- `pubspec.yaml`: `firebase_core`, `firebase_messaging`, `googleapis_auth` (shudhu sender er jonno).
- `android/settings.gradle.kts`, `android/app/build.gradle.kts`: `com.google.gms.google-services` plugin, **shudhu `android/app/google-services.json` thakle.** File na thakle app ager motoi build hoy, shudhu push thake na.
- `AndroidManifest.xml`: app bondho thakleo push er channel (`updates`) ar icon (`ic_notify`).
- `lib/notifications/push_service.dart`: Firebase chalu kora, login er por token save, Settings e kono dhoron bondho korle seta server ke janano, sign out e token muche fela, app khola thakle push dekhano, tap korle Notifications page.
- `lib/notifications/push_store.dart`: token er table (niche dekhun).
- `lib/settings/reminders.dart`: `updates` channel, ar ek jaygay tap dhora (reminder ar push ekoi plugin use kore).
- `lib/auth/auth_service.dart`: `beforeSignOut` hook (sign out, ba 12 ghonta shesh hole token muche).
- `lib/screens/home_screen.dart`: login er por register.

**Sender:**
- `lib/notifications/push_sender.dart`: kake ki pathabe tar logic.
- `bin/push_sender.dart`: program. Firebase HTTP v1 diye pathay (service account).
- `deploy/push-sender/setup.sh`: Ubuntu VPS e install, systemd service.

**Notun table** (app ar sender nijei banay, `CREATE TABLE IF NOT EXISTS`; ERP er Prisma schema te nei, ERP egulo chhoy na):

| Table | Ki |
|---|---|
| `app_device_tokens` | phone er token, login (`userId`), bondho kora dhoron (`muted`) |
| `app_push_users` | login kobe theke push pay (`since`), ager jinish seeded kina |
| `app_push_log` | protita push (`key`), jate kichu duibar na jay |

## 3. Setup (apnar kaj)

### 3.1 Firebase project
1. https://console.firebase.google.com e notun project: **Bridge One**.
2. **Add app › Android**, package name: `com.marinersgroup.bridge_one`.
3. `google-services.json` download kore rakhun: `F:\Bridge One\android\app\google-services.json`. (git ignore kora.)
4. **Project settings › Service accounts › Generate new private key**: ekta JSON file ashbe. Eta **gopon**: kauke diben na, git e diben na. Eta shudhu VPS e lagbe.

### 3.2 Notun APK
`flutter build apk --release`, tarpor phone e install. Login korle "Allow notifications" chaibe.

### 3.3 VPS e sender
```bash
git clone <Bridge One repo> ~/bridge-one && cd ~/bridge-one
sudo bash deploy/push-sender/setup.sh      # prothombar: settings file banay
sudo nano /etc/bridge-one-push/env         # DATABASE_URL= (app er .env er link, quote chara)
sudo cp service-account.json /etc/bridge-one-push/service-account.json
sudo bash deploy/push-sender/setup.sh      # build, ekbar test run, service chalu
journalctl -u bridge-one-push -f           # log
```
Code bodlale: `git pull` kore abar `sudo bash deploy/push-sender/setup.sh`.

Prothom run e live database e upore 3 ta table toiri hobe.

### 3.4 Test
1. Duita phone e duita alada login (dhoren SR ar tar approver).
2. SR ekta document dey (ba ERP theke banan) jeta approver er stage e jay.
3. ~1 minute er moddhe shudhu approver er phone e push ashe kina. SR er phone e ashle bhul.
4. Approver approve korle SR er kache "approved" push ashe kina (jodi ERP oi document er jonno notification likhe).
5. Settings › Notifications e "Waiting for my approval" bondho kore abar try: ar ashbe na.
6. Sign out: oi phone e ar push ashbe na.

## 4. Ja baki / jana shima
- **iPhone:** kora hoyni (APNs key, `GoogleService-Info.plist` lagbe).
- **Approval page khola:** push e tap korle Notifications page khole, document ta sorasori na.
- **Deri:** proti minute dekhe, tai prayi 1 minute porjonto deri.
- Ek run e ek login er jonno shorbochcho 10 ta push. Baki gula porer run e jay.
