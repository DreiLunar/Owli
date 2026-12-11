<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:6D28D9,50:8B5CF6,100:C4B5FD&height=260&section=header&text=✦%20OWLI%20✦&fontSize=85&fontColor=FFFFFF&fontAlignY=38&desc=★%20Your%20Smart%20Companion%20for%20Smarter%20Studying%20★&descAlignY=58&descSize=17&animation=twinkling" width="100%" />

</div>

<div align="center">

### 🦉 Study smarter. Stay focused. Learn better.

**An AI-powered study and productivity companion designed to make learning more organized, interactive, and efficient.**

<br/>

![Flutter](https://img.shields.io/badge/Flutter-Framework-7C3AED?style=for-the-badge&logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-Language-8B5CF6?style=for-the-badge&logo=dart&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-Backend-A78BFA?style=for-the-badge&logo=firebase&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Android-C4B5FD?style=for-the-badge&logo=android&logoColor=white)

<br/>

[Features](#-features) • [Architecture](#-application-architecture) • [Installation](#-getting-started) • [Team](#-development-team)

</div>

---

## 💜 About Owli

**Owli** is a mobile study companion application built to help students manage their learning materials, improve study habits, and make studying more engaging.

By combining AI-assisted learning tools, flashcard management, note organization, and productivity features, Owli provides students with a convenient space to organize their academic activities and track their learning progress.

Whether reviewing flashcards, creating study materials, or managing focus sessions, Owli helps students make every study session count.

<div align="center">

| 📚 Organized Learning | 🤖 AI-Assisted Studying | ⏱️ Better Productivity |
|:---:|:---:|:---:|
| Manage notes and flashcards | Generate learning materials | Build consistent study habits |

</div>

---

## ✨ Features

Owli brings together learning, organization, and productivity tools in one application.

### 📚 Study and Learning

| Feature | Description |
|:---|:---|
| **Flashcard Management** | Create, organize, and manage flashcards for different subjects. |
| **AI Flashcard Generation** | Generate flashcards from study notes and learning materials. |
| **AI Reviewer** | Generate reviewers to help organize and summarize important information. |
| **AI-Generated Quizzes** | Create quizzes to test knowledge and reinforce learning. |
| **Study Summaries** | Generate concise summaries from study materials. |
| **Spaced Repetition** | Review flashcards using a schedule designed to support long-term retention. |
| **Search and Filters** | Find and organize notes, decks, and study materials. |

### 👥 Study Groups

| Feature | Description |
|:---|:---|
| **Study Groups** | Create or join study groups to connect with other learners, organize group study activities, and support collaborative learning. |

### 📝 Notes and File Management

| Feature | Description |
|:---|:---|
| **Notes Management** | Create and manage personal study notes. |
| **Rich Text Support** | Format notes for improved readability. |
| **PDF Attachments** | Attach PDF documents to study materials. |
| **OCR Support** | Extract text from supported images and documents. |
| **File Import** | Import study materials from TXT, DOCX, and CSV files. |
| **Archive and Trash** | Keep inactive and deleted study materials organized. |
| **Data Export and Import** | Export and import supported study data in JSON and CSV formats. |

### ⏱️ Productivity and Focus

| Feature | Description |
|:---|:---|
| **Pomodoro Timer** | Organize focused study sessions and breaks. |
| **Live Pomodoro Notification** | Monitor ongoing focus sessions through a live notification. |
| **Floating Study Bubble** | Access quick flashcard reviews through a draggable Owli icon. |
| **Doomscroll Shield** | Receive reminders when spending too much time on distracting applications while study cards are due. |
| **Home Screen Widget** | Review due flashcards and check study streaks from the home screen. |
| **Study Reminders** | Receive reminders to maintain a consistent study routine. |
| **Study Goals** | Set learning goals and monitor progress. |
| **Calendar View** | View and organize study activities through a calendar. |
| **Achievements and Streaks** | Track study consistency and celebrate learning milestones. |

### 📊 Progress and Insights

| Feature | Description |
|:---|:---|
| **Progress Insights** | View study progress and learning statistics to monitor performance, track improvements, and identify study habits. |

### 🔐 Account and Accessibility

| Feature | Description |
|:---|:---|
| **User Authentication** | Authenticate user accounts through Firebase Authentication. |
| **Email Verification** | Verify accounts through email. |
| **Account Management** | Manage account information and account-related actions. |
| **Account Deletion** | Request deletion of account-related data. |
| **Accessibility Support** | Includes larger text, screen reader support, and reduced-motion considerations. |

---

## 🛠️ Technology Stack

The application is developed using Flutter and supported by Firebase and other packages.

| Technology | Purpose |
|:---:|:---|
| <img src="https://cdn.jsdelivr.net/gh/devicons/devicon/icons/flutter/flutter-original.svg" width="35"/> **Flutter** | Application framework |
| <img src="https://cdn.jsdelivr.net/gh/devicons/devicon/icons/dart/dart-original.svg" width="35"/> **Dart** | Programming language |
| <img src="https://cdn.jsdelivr.net/gh/devicons/devicon/icons/firebase/firebase-plain.svg" width="35"/> **Firebase** | Backend services |
| **Firebase Authentication** | User authentication and email verification |
| **Cloud Firestore** | Cloud-based database |
| **Riverpod** | State management |
| **GoRouter** | Navigation and routing |
| **Material UI** | Interface components |
| **Cupertino Icons** | Icon library |

---
## Application Architecture

Owli follows a layered application architecture consisting of the following components:

```text
                    USER
                      |
                      v
          FLUTTER PRESENTATION LAYER
                      |
                      v
          STATE MANAGEMENT & NAVIGATION
                 /          \
                v            v
             RIVERPOD     GOROUTER
                 \          /
                  v        v
              APPLICATION LOGIC
                      |
          +-----------+-----------+
          |           |           |
          v           v           v
    AUTHENTICATION  DATABASE   AI & STUDY
       SERVICE      SERVICE     SERVICES
          |           |           |
          v           v           v
      FIREBASE     CLOUD       FLASHCARDS
        AUTH      FIRESTORE     QUIZZES
                              SUMMARIES

                      |
                      v
             DEVICE FEATURES
                      |
          +-----------+-----------+
          |           |           |
          v           v           v
      NOTIFICATIONS WIDGETS  FLOATING BUBBLE
```

### Architecture Components

| Component | Description |
|:---|:---|
| Flutter | Builds the application's user interface. |
| Riverpod | Manages application state. |
| GoRouter | Handles application navigation. |
| Application Logic | Coordinates application features. |
| Firebase Authentication | Handles user authentication and email verification. |
| Cloud Firestore | Stores and manages cloud-based application data. |
| AI and Study Services | Supports AI-assisted learning functionality. |
| Device Features | Supports notifications, widgets, and floating study tools. |
---

## 📦 Project Dependencies

Main dependencies declared in `pubspec.yaml`:

```yaml
dependencies:
  flutter:
    sdk: flutter

  material_ui: ^1.1.0
  cupertino_icons: ^1.0.8

  firebase_core: ^5.2.0
  firebase_auth: ^7.1.0
  cloud_firestore: ^7.2.0

  flutter_riverpod: ^3.5.0
  go_router: ^18.1.4

dev_dependencies:
  flutter_test:
    sdk: flutter

  flutter_lints: ^6.0.0
```

---

## 🚀 Getting Started

Follow these steps to set up and run Owli locally.

### Prerequisites

Make sure you have the following installed:

- [Flutter SDK](https://docs.flutter.dev/get-started/install)
- [Dart SDK](https://dart.dev/get-dart)
- [Git](https://git-scm.com/)
- [Visual Studio Code](https://code.visualstudio.com/) or Android Studio
- Android emulator or physical Android device

### Installation

**1. Clone the repository**

```bash
git clone https://github.com/DreiLunar/Owli.git
```

**2. Open the project directory**

```bash
cd Owli
```

**3. Install dependencies**

```bash
flutter pub get
```

**4. Configure Firebase**

Ensure the Firebase project configuration files and platform setup are available.

For additional instructions, visit the [FlutterFire documentation](https://firebase.google.com/docs/flutter/setup).

**5. Run the application**

```bash
flutter run
```

---

## 🧪 Testing and Code Analysis

Run the Flutter test suite:

```bash
flutter test
```

Analyze the project for potential issues:

```bash
flutter analyze
```

---

## 📱 Application Preview

<div align="center">

### A Look Inside Owli

| Home Screen | Flashcards | Study Dashboard |
|:---:|:---:|:---:|
| ![Home Screen](screenshots/home.png) | ![Flashcards](screenshots/flashcards.png) | ![Dashboard](screenshots/dashboard.png) |

</div>

---

## 👥 Development Team

Meet the team behind Owli!

| Contributor | GitHub Account |
|:---:|:---:|
| **Edrian Angsioco** | [@monkozen](https://github.com/monkozen) |
| **Nathaniel Abrigo** | [@Invxty](https://github.com/Invxty) |
| **Von Andrei Lunar** | [@DreiLunar](https://github.com/DreiLunar) |
| **Christine Nicole Miranda** | [@Tinintinti](https://github.com/Tinintinti) |

---

<div align="center">

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:6D28D9,50:8B5CF6,100:C4B5FD&height=220&section=footer&text=✦%20OWLI%20✦&fontSize=55&fontColor=FFFFFF&fontAlignY=40&desc=Study%20smarter.%20Stay%20focused.%20Learn%20better.&descAlignY=60&descSize=16&animation=twinkling" width="100%" />

<sub>Made with 💜 by the Owli Development Team.</sub>

<sub>© 2026 Owli. All rights reserved.</sub>

</div>
