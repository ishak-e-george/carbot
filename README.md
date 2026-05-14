# 🚗 ESP32 RC Car Controller

Control a **12V / 100RPM** two-motor RC car over WiFi using Flutter app + ESP32 HTTP server.

---

## Project Structure

```
car-race/
├── car_controller/          # Flutter mobile app
│   └── lib/main.dart
└── esp32_code/
    └── car_controller.ino   # Arduino sketch for ESP32
```

---

## Motor Logic

| Command  | Motor A (LEFT) | Motor B (RIGHT) | Result         |
|----------|---------------|----------------|----------------|
| FORWARD  | Forward       | Forward        | Car goes ahead |
| BACKWARD | Backward      | Backward       | Car goes back  |
| LEFT     | Backward      | Forward        | Car turns left |
| RIGHT    | Forward       | Backward       | Car turns right|
| STOP     | Stop          | Stop           | Car stops      |

---

## Wiring (2 × BTS7960 Motor Drivers)

> ⚠️ **12 V Power Required** — Both BTS7960 boards need a **12 V** supply on their `Vin` terminals.
> BTS7960 has only ~0.3 V internal drop (vs L298N's ~2 V), so motors get nearly full 12 V at PWM 255.

> ⛔ **Never** set RPWM and LPWM HIGH simultaneously on the same BTS7960 — this causes a shoot-through short. The firmware handles this safely.

```
── LEFT Motor BTS7960 ──────────────────────────────────
ESP32 GPIO 26 → BTS7960_L  RPWM  (Forward PWM)
ESP32 GPIO 27 → BTS7960_L  LPWM  (Backward PWM)
ESP32 GPIO 14 → BTS7960_L  R_EN  (set HIGH in firmware)
ESP32 GPIO 12 → BTS7960_L  L_EN  (set HIGH in firmware)
BTS7960_L B+ / B− → LEFT motor terminals

── RIGHT Motor BTS7960 ─────────────────────────────────
ESP32 GPIO 25 → BTS7960_R  RPWM  (Forward PWM)
ESP32 GPIO 33 → BTS7960_R  LPWM  (Backward PWM)
ESP32 GPIO 32 → BTS7960_R  R_EN  (set HIGH in firmware)
ESP32 GPIO 4  → BTS7960_R  L_EN  (set HIGH in firmware)
BTS7960_R B+ / B− → RIGHT motor terminals

── Power ───────────────────────────────────────────────
Both BTS7960 Vin → 12 V battery or adapter
Both BTS7960 GND → Common GND
ESP32 GND        → Common GND
ESP32 VIN        → 5 V USB or voltage regulator
```

### Speed / PWM Notes (BTS7960)

| Parameter | Value | Reason |
|---|---|---|
| `MIN_SPEED` | 80 / 255 | BTS7960 low drop → motor starts at ~31% duty |
| `DEFAULT_SPEED` | 180 / 255 | ~71% – smooth, controlled speed for 100 RPM |
| Turn reduction | ×0.70 | Smooth pivot turns without spinning too fast |
| PWM Frequency | 20 kHz | Above audible range; BTS7960 supports up to 25 kHz |

---

## ESP32 Setup

1. Open `esp32_code/car_controller.ino` in **Arduino IDE**
2. Install board: `ESP32 by Espressif` via Board Manager
3. Edit WiFi credentials at the top of the file:
   ```cpp
   const char* WIFI_SSID     = "YourWiFiSSID";
   const char* WIFI_PASSWORD = "YourWiFiPass";
   ```
4. Select board: **ESP32 Dev Module**
5. Upload the sketch
6. Open Serial Monitor at **115200 baud**
7. Note the **IP address** printed after connecting (e.g. `192.168.1.105`)

---

## Flutter App Setup

1. Install Flutter SDK
2. Run:
   ```bash
   cd car_controller
   flutter pub get
   flutter run
   ```
3. On the settings screen:
   - Enter your **WiFi SSID** (for reference)
   - Enter the **ESP32 IP** from Serial Monitor
   - Port: `80`
4. Tap **CONNECT**

---

## HTTP API

| Endpoint | Description |
|---|---|
| `GET /ping` | Health check → `pong` |
| `GET /cmd?dir=FORWARD&speed=200` | Move forward at speed 200 |
| `GET /cmd?dir=BACKWARD&speed=150` | Move backward at speed 150 |
| `GET /cmd?dir=LEFT&speed=180` | Turn left |
| `GET /cmd?dir=RIGHT&speed=180` | Turn right |
| `GET /cmd?dir=STOP` | Stop motors |

Speed range: **0–255** (PWM duty cycle)
