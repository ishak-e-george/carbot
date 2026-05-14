/*
 * ============================================================
 *  ESP32 RC Car – Dual BTS7960 Motor Controller (HTTP Server)
 * ============================================================
 *  Motor Specs  : 12 V, 100 RPM (brushed DC gear motor)
 *  Motor Drivers: 2 × BTS7960 43A High-Power H-Bridge
 *                 One BTS7960 per motor (LEFT and RIGHT)
 *
 *  ── BTS7960 Pin Description ─────────────────────────────────
 *  RPWM → PWM input for FORWARD direction (duty = speed)
 *  LPWM → PWM input for BACKWARD direction (duty = speed)
 *  R_EN → Enable forward half-bridge  (HIGH = active)
 *  L_EN → Enable backward half-bridge (HIGH = active)
 *  VCC  → 5 V logic supply (from ESP32 3.3 V is also OK)
 *  GND  → Common ground
 *  B+   → Motor terminal (+)
 *  B-   → Motor terminal (-)
 *
 *  ── Control Logic ────────────────────────────────────────────
 *  FORWARD  → RPWM = PWM(speed), LPWM = 0   (both motors)
 *  BACKWARD → RPWM = 0,          LPWM = PWM(speed) (both)
 *  STOP     → RPWM = 0,          LPWM = 0   (both motors)
 *  LEFT     → Left motor BACKWARD, Right motor FORWARD
 *  RIGHT    → Left motor FORWARD,  Right motor BACKWARD
 *
 *  ── Wiring ───────────────────────────────────────────────────
 *
 *  LEFT Motor BTS7960:
 *   ESP32 GPIO 26 → BTS7960_L RPWM  (forward PWM)
 *   ESP32 GPIO 27 → BTS7960_L LPWM  (backward PWM)
 *   ESP32 GPIO 14 → BTS7960_L R_EN  (tied HIGH in setup)
 *   ESP32 GPIO 12 → BTS7960_L L_EN  (tied HIGH in setup)
 *   BTS7960_L B+/B− → LEFT motor terminals
 *
 *  RIGHT Motor BTS7960:
 *   ESP32 GPIO 25 → BTS7960_R RPWM  (forward PWM)
 *   ESP32 GPIO 33 → BTS7960_R LPWM  (backward PWM)
 *   ESP32 GPIO 32 → BTS7960_R R_EN  (tied HIGH in setup)
 *   ESP32 GPIO 4  → BTS7960_R L_EN  (tied HIGH in setup)
 *   BTS7960_R B+/B− → RIGHT motor terminals
 *
 *  Power:
 *   BTS7960 Vin (both) → 12 V battery/adapter
 *   BTS7960 GND (both) → Common GND
 *   ESP32 GND          → Common GND
 *   ESP32 VIN          → 5 V from USB or battery regulator
 *
 *  ── HTTP API ─────────────────────────────────────────────────
 *   GET /ping             → Health check → "pong"
 *   GET /cmd?dir=X&speed=Y
 *       dir  : FORWARD | BACKWARD | LEFT | RIGHT | STOP
 *       speed: 80–255  (8-bit PWM, clamped to MIN_SPEED)
 *
 *  ⚠️  BTS7960 Note: NEVER set RPWM and LPWM HIGH at the same
 *      time — that causes a shoot-through short. The code
 *      always zeroes one side before driving the other.
 * ============================================================
 */

#include <WiFi.h>
#include <WebServer.h>
#include <WiFiUDP.h>

// ── WiFi Credentials (CHANGE THESE) ──────────────────────────
const char* WIFI_SSID     = "wifi";      // ← phone hotspot name
const char* WIFI_PASSWORD = "12345678911";  // ← phone hotspot password
// ─────────────────────────────────────────────────────────────

// ── LEFT Motor BTS7960 Pins ───────────────────────────────────
#define L_RPWM  26   // Forward PWM   (LEDC channel 0)
#define L_LPWM  27   // Backward PWM  (LEDC channel 1)
#define L_R_EN  14   // Enable forward  half-bridge → set HIGH
#define L_L_EN  12   // Enable backward half-bridge → set HIGH

// ── RIGHT Motor BTS7960 Pins ──────────────────────────────────
#define R_RPWM  25   // Forward PWM   (LEDC channel 2)
#define R_LPWM  33   // Backward PWM  (LEDC channel 3)
#define R_R_EN  32   // Enable forward  half-bridge → set HIGH
#define R_L_EN   4   // Enable backward half-bridge → set HIGH

// ── PWM (LEDC) Configuration ──────────────────────────────────
// ESP32 Arduino Core v3.x API: no channel numbers needed.
// Use ledcAttach(pin, freq, res) and ledcWrite(pin, duty).
#define PWM_FREQ       20000  // 20 kHz – inaudible; BTS7960 supports ≤25 kHz
#define PWM_RESOLUTION 8      // 8-bit → 0–255

// ── Motor Constants (12 V / 100 RPM on BTS7960) ───────────────
// BTS7960 voltage drop ≈ 0.3 V (vs L298N ≈ 2 V) so motors start
// reliably at a lower duty cycle than on an L298N.
#define MIN_SPEED        80   // ~31 % – minimum to overcome static friction
#define DEFAULT_SPEED   180   // ~71 % – safe cruising speed for 100 RPM
// Turning uses a reduced fraction of speed for smooth pivots
#define TURN_SPEED_RATIO 0.70f

// ── HTTP Server ───────────────────────────────────────────────
WebServer server(80);

// ── UDP Discovery (port 4444) ─────────────────────────────────
// Flutter sends "DISCOVER_CAR" broadcast → ESP32 replies with IP
WiFiUDP udpServer;
#define UDP_PORT 4444

// ─────────────────────────────────────────────────────────────
// Helpers
// ─────────────────────────────────────────────────────────────

// Clamp speed: 0 stays 0; anything > 0 is raised to MIN_SPEED
int clampSpeed(int speed) {
  if (speed <= 0) return 0;
  return constrain(speed, MIN_SPEED, 255);
}

// Safely drive one BTS7960 — zero the inactive side first (anti shoot-through)
// fwdPin/bwdPin are the actual GPIO pin numbers (Core v3.x: write by pin)
void btsSet(int fwdPin, int bwdPin, int fwdPWM, int bwdPWM) {
  if (fwdPWM == 0)  ledcWrite(fwdPin, 0);
  if (bwdPWM == 0)  ledcWrite(bwdPin, 0);
  if (fwdPWM > 0)   ledcWrite(fwdPin, fwdPWM);
  if (bwdPWM > 0)   ledcWrite(bwdPin, bwdPWM);
}

// LEFT motor  (pass pin numbers directly – Core v3.x API)
void leftForward(int speed)  { btsSet(L_RPWM, L_LPWM, clampSpeed(speed), 0); }
void leftBackward(int speed) { btsSet(L_RPWM, L_LPWM, 0, clampSpeed(speed)); }
void leftStop()              { btsSet(L_RPWM, L_LPWM, 0, 0); }

// RIGHT motor
void rightForward(int speed)  { btsSet(R_RPWM, R_LPWM, clampSpeed(speed), 0); }
void rightBackward(int speed) { btsSet(R_RPWM, R_LPWM, 0, clampSpeed(speed)); }
void rightStop()              { btsSet(R_RPWM, R_LPWM, 0, 0); }

void stopAll() {
  leftStop();
  rightStop();
}

// ─────────────────────────────────────────────────────────────
// HTTP Handlers
// ─────────────────────────────────────────────────────────────
void addCORSHeaders() {
  server.sendHeader("Access-Control-Allow-Origin", "*");
  server.sendHeader("Access-Control-Allow-Methods", "GET");
  server.sendHeader("Access-Control-Allow-Headers", "Content-Type");
}

void handlePing() {
  addCORSHeaders();
  server.send(200, "text/plain", "pong");
  Serial.println("[HTTP] /ping → pong");
}

void handleCommand() {
  addCORSHeaders();

  if (!server.hasArg("dir")) {
    server.send(400, "text/plain", "Missing 'dir' parameter");
    return;
  }

  String dir   = server.arg("dir");
  int    speed = DEFAULT_SPEED;
  if (server.hasArg("speed")) {
    speed = server.arg("speed").toInt();
    speed = constrain(speed, 0, 255);
  }

  int turnSpeed = (int)(speed * TURN_SPEED_RATIO);

  Serial.printf("[CMD] dir=%-9s  speed=%3d  turnSpeed=%3d\n",
                dir.c_str(), speed, turnSpeed);

  if (dir == "FORWARD") {
    // ── Both motors forward (same direction) ──────────────────
    leftForward(speed);
    rightForward(speed);

  } else if (dir == "BACKWARD") {
    // ── Both motors backward (same direction) ─────────────────
    leftBackward(speed);
    rightBackward(speed);

  } else if (dir == "LEFT") {
    // ── Differential: Left backward, Right forward ────────────
    // → car pivots LEFT
    leftBackward(turnSpeed);
    rightForward(turnSpeed);

  } else if (dir == "RIGHT") {
    // ── Differential: Left forward, Right backward ────────────
    // → car pivots RIGHT
    leftForward(turnSpeed);
    rightBackward(turnSpeed);

  } else if (dir == "STOP") {
    stopAll();

  } else {
    server.send(400, "text/plain", "Unknown direction: " + dir);
    return;
  }

  String json = "{\"ok\":true,\"dir\":\"" + dir +
                "\",\"speed\":"     + String(speed) +
                ",\"turnSpeed\":"   + String(turnSpeed) + "}";
  server.send(200, "application/json", json);
}

void handleNotFound() {
  addCORSHeaders();
  server.send(404, "text/plain", "Not found");
}

// ─────────────────────────────────────────────────────────────
// Setup
// ─────────────────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  delay(200);
  Serial.println("\n======== ESP32 Dual BTS7960 RC Car ========");

  // ── Enable pins (keep HIGH so driver is always armed) ───────
  pinMode(L_R_EN, OUTPUT); digitalWrite(L_R_EN, HIGH);
  pinMode(L_L_EN, OUTPUT); digitalWrite(L_L_EN, HIGH);
  pinMode(R_R_EN, OUTPUT); digitalWrite(R_R_EN, HIGH);
  pinMode(R_L_EN, OUTPUT); digitalWrite(R_L_EN, HIGH);

  // ── LEDC PWM setup (ESP32 Arduino Core v3.x) ─────────────────
  // New API: ledcAttach(pin, freq, resolution) – no channel numbers
  ledcAttach(L_RPWM, PWM_FREQ, PWM_RESOLUTION);  // LEFT  forward
  ledcAttach(L_LPWM, PWM_FREQ, PWM_RESOLUTION);  // LEFT  backward
  ledcAttach(R_RPWM, PWM_FREQ, PWM_RESOLUTION);  // RIGHT forward
  ledcAttach(R_LPWM, PWM_FREQ, PWM_RESOLUTION);  // RIGHT backward

  stopAll(); // Safety: ensure motors start at rest

  // ── WiFi ─────────────────────────────────────────────────────
  Serial.println("--------------------------------------------");
  Serial.printf ("[WiFi] SSID     : \"%s\"\n", WIFI_SSID);
  Serial.printf ("[WiFi] Password : \"%s\"\n", WIFI_PASSWORD);
  Serial.println("[WiFi] Starting connection...");

  WiFi.disconnect(true);   // clear any old connection
  delay(100);
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);

  int tries = 0;
  while (WiFi.status() != WL_CONNECTED && tries < 40) {
    delay(500);
    tries++;

    // Print status code meaning every 5 tries
    if (tries % 5 == 0) {
      int st = WiFi.status();
      Serial.printf("\n[WiFi] After %d s, status = %d", tries / 2, st);
      switch (st) {
        case WL_IDLE_STATUS:     Serial.print(" (IDLE – not started yet)"); break;
        case WL_NO_SSID_AVAIL:   Serial.print(" *** SSID NOT FOUND – hotspot off or wrong name ***"); break;
        case WL_SCAN_COMPLETED:  Serial.print(" (scan done)"); break;
        case WL_CONNECT_FAILED:  Serial.print(" *** CONNECT FAILED – wrong password? ***"); break;
        case WL_CONNECTION_LOST: Serial.print(" (connection lost)"); break;
        case WL_DISCONNECTED:    Serial.print(" (disconnected / still trying)"); break;
        default:                 Serial.printf(" (code %d)", st); break;
      }
      Serial.println();
    } else {
      Serial.print(".");
    }
  }
  Serial.println();
  Serial.println("--------------------------------------------");

  if (WiFi.status() == WL_CONNECTED) {
    Serial.println("[WiFi] ✓ CONNECTED!");
    Serial.printf ("[WiFi]   IP Address : %s\n", WiFi.localIP().toString().c_str());
    Serial.printf ("[WiFi]   Gateway    : %s\n", WiFi.gatewayIP().toString().c_str());
    Serial.printf ("[WiFi]   SSID       : %s\n", WiFi.SSID().c_str());
    Serial.printf ("[WiFi]   Signal     : %d dBm\n", WiFi.RSSI());
  } else {
    Serial.println("[WiFi] ✗ FAILED TO CONNECT");
    Serial.printf ("[WiFi]   Final status code : %d\n", WiFi.status());
    Serial.println("[WiFi]   CHECKLIST:");
    Serial.println("[WiFi]   1. Is your phone hotspot ON?");
    Serial.println("[WiFi]   2. SSID must match exactly (case-sensitive!)");
    Serial.println("[WiFi]   3. Password must be correct");
    Serial.println("[WiFi]   4. Try turning hotspot OFF and ON again");
    Serial.println("[WiFi]   5. Some phones block ESP32 – enable '2.4GHz' band");
    Serial.println("[WiFi]   Restarting in 5s to retry...");
    delay(5000);
    ESP.restart();   // auto-restart to retry
  }

  // ── UDP Discovery server ──────────────────────────────────────
  if (WiFi.status() == WL_CONNECTED) {
    udpServer.begin(UDP_PORT);
    Serial.printf("[UDP]  Discovery listening on port %d\n", UDP_PORT);
  }

  // ── HTTP Routes ─────────────────────────────────────────────
  server.on("/ping", HTTP_GET, handlePing);
  server.on("/cmd",  HTTP_GET, handleCommand);
  server.onNotFound(handleNotFound);
  server.begin();

  Serial.println("  HTTP server on port 80");
  Serial.println("  Endpoints:");
  Serial.println("    GET /ping");
  Serial.printf ("    GET /cmd?dir=FORWARD|BACKWARD|LEFT|RIGHT|STOP&speed=%d-255\n", MIN_SPEED);
  Serial.println("  Driver : 2 × BTS7960 43A");
  Serial.printf ("  Motor  : 12V / 100RPM  |  MIN=%d  DEFAULT=%d\n", MIN_SPEED, DEFAULT_SPEED);
  Serial.println("===========================================\n");
}

// ─────────────────────────────────────────────────────────────
// Loop
// ─────────────────────────────────────────────────────────────
void loop() {
  server.handleClient();

  // ── UDP Auto-Discovery ─────────────────────────────────────
  // Flutter sends "DISCOVER_CAR" → we reply with our IP in JSON
  int pktSize = udpServer.parsePacket();
  if (pktSize > 0) {
    char buf[32] = {0};
    int len = udpServer.read(buf, sizeof(buf) - 1);
    buf[len] = '\0';
    if (strcmp(buf, "DISCOVER_CAR") == 0) {
      String resp = "{\"ip\":\"" + WiFi.localIP().toString() +
                    "\",\"name\":\"ESP32-Car\"}";
      udpServer.beginPacket(udpServer.remoteIP(), udpServer.remotePort());
      udpServer.print(resp);
      udpServer.endPacket();
      Serial.printf("[UDP] Discovery → replied: %s\n", resp.c_str());
    }
  }

  // ── WiFi watchdog ──────────────────────────────────────────
  static bool wasConnected = true;
  bool nowConnected = (WiFi.status() == WL_CONNECTED);
  if (wasConnected && !nowConnected) {
    Serial.println("[WiFi] Lost – stopping motors");
    stopAll();
  }
  if (!nowConnected) {
    WiFi.reconnect();
    delay(3000);
  }
  wasConnected = nowConnected;
}
