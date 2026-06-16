# FitPulse — Smart Fitness Tracker

A full-featured mobile fitness application built with Flutter. FitPulse helps users track workouts, monitor health metrics, log exercise sessions with GPS, and get AI-powered training recommendations — all in one app.

---

## Features

### Analytics & Goals
- Calorie burn charts across daily, weekly, and monthly periods
- AI-powered workout recommendations using a TFLite model trained on workout history and user goals
- Set and track up to 3 personal fitness goals (calories burned, steps walked, distance run)
- Deadline warnings and goal progress tracking with unit-system awareness (metric/imperial)

### Workout Programs
- Create and manage custom workout programs with exercises, sets, reps, and instructions
- AI-assisted rep counting via Google ML Kit pose detection (squats, push-ups, jumping jacks)
- Manual tap-to-count fallback for any exercise type
- Rest timer between sets, workout completion summary with calorie estimation
- Per-user workout history and calorie burn logging

### Exercise & GPS Tracking
- Real-time GPS route tracking using OpenStreetMap via `flutter_map`
- Live stats: steps, distance, speed, calories — updated every second
- Automatic walk detection using the device pedometer (background foreground service)
- Auto-save detected walks with step count and calorie estimates
- Manual exercise entry with date, duration, distance, steps, and notes
- Goal progress bars for steps, distance, and calories during live sessions
- Route playback on a map in exercise detail view

### Health Monitor
- Heart rate measurement using the rear camera and flash (PPG-based)
- Water intake logging with beverage type, custom amounts, and daily goal tracking
- Weight logging with metric/imperial support and trend tracking
- Combined today's log sorted chronologically across all health metrics

### User Accounts & Admin
- Secure registration and login with SHA-256 password hashing
- "Keep me signed in" session persistence via SharedPreferences
- Forgot password / reset flow
- Per-user data isolation across all modules
- Admin panel (hardcoded credentials) for viewing, creating, editing, and deleting user accounts

### Settings & Personalization
- Dark mode support across all screens
- Metric and imperial unit switching (kg/lbs, km/miles)
- GPS tracking toggle, auto-detect workout toggle
- Personal profile: username, height, gender, weight display
- Notification toggles for goals and workout reminders

---

## Tech Stack

| Layer | Technology |
|---|---|
| Framework | Flutter (Dart) |
| Local Database | SQLite via `sqflite` |
| State Management | Provider |
| Maps | `flutter_map` + OpenStreetMap tiles |
| Pose Detection | Google ML Kit Pose Detection |
| ML Inference | TFLite Flutter (`tflite_flutter`) |
| Location | `geolocator` |
| Pedometer | `pedometer` |
| Background Service | `flutter_foreground_task` |
| Notifications | `flutter_local_notifications` |
| Image Picker | `image_picker` |
| Session Storage | `shared_preferences` |
| Camera | `camera` |
| Permissions | `permission_handler` |

---

## Project Structure

```
lib/
├── controllers/          # Business logic (exercise, location, pedometer, analytics, workout)
├── models/               # Data models (exercise, heart rate, user, water, weight, workout, goals)
├── services/
│   └── database/         # SQLite services (heart rate DB, exercise DB, workout DB)
│   └── ...               # Calorie calculator, notification service, step tracking service
├── views/
│   ├── analytic_view/    # Analytics dashboard, goals, profile, settings
│   ├── exercise_view/    # Exercise list, live session, detail, add/edit, goal settings
│   ├── heart_rate_view/  # Heart rate monitor, water intake, weight log
│   └── workout_view/     # Workout programs, tracking page with pose detection
├── widgets/              # Shared widgets and pose overlay painter
├── admin_panel_screen.dart
└── main.dart
```

---

## Getting Started

### Prerequisites
- Flutter SDK `^3.10.7`
- Android SDK (API 21+) or iOS 13+
- A physical device is recommended for camera, GPS, and pedometer features

### Setup

```bash
git clone https://github.com/your-username/fitpulse.git
cd fitpulse
flutter pub get
flutter run
```

### Android Manifest additions required

Add inside `<manifest>`:
```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
```

Add inside `<application>`:
```xml
<service
    android:name="com.baseflow.geolocator.GeolocatorService"
    android:foregroundServiceType="location"
    android:exported="false" />
```

### Assets required

Place the following in your `assets/` directory:
- `assets/images/fitpulse.png` — app logo
- `assets/ml/workout_recommender.tflite` — TFLite model for workout recommendations

---

## Database Architecture

The app uses three separate SQLite databases to isolate concerns:

- `fitpulse.db` — Users, HeartRate, WaterIntake, Weight (with foreign key cascades)
- `fitness_app.db` — Exercise sessions (tagged per user via `user_id`)
- `workout_database.db` — Workouts, workout exercises, workout history

All data is scoped to the currently logged-in user. The admin panel manages user records directly in `fitpulse.db`.

---

## Known Limitations

- Heart rate measurement accuracy depends on device camera quality and lighting conditions
- Pose detection requires good lighting and full-body visibility in frame
- Auto-detect walk thresholds are currently set to testing values (short windows) — production values are commented in the source
- The admin password is hardcoded in `admin_panel_screen.dart` and should not be used in a production deployment

---

## Contributors

This project was built as a Mobile Application Development (MAD) assignment by a team of students, with each member owning a module:

| Module | Area |
|---|---|
| Analytics & AI | Goals, calorie charts, TFLite recommendation engine |
| Exercise & GPS | Live tracking, auto-detect walk, pedometer, route map |
| Health Monitor | Heart rate camera, water intake, weight log |
| Workout Programs | Workout CRUD, pose detection tracking, exercise library |

---

## License

This project is for educational purposes. All rights reserved by the respective contributors.
