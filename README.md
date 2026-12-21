# ThinQGuard — Flutter IoT Monitoring App

A simple, white-themed Flutter mobile application for monitoring IoT devices and **ML Attack Predictions** connected to a **Raspberry Pi 4 Model B** running **ThingsBoard Edge**.

---

## 1. Architecture

```text
Python Device Simulators
        │  MQTT (tcp/1883)
        ▼
Raspberry Pi 4 Model B
  └─ ThingsBoard Edge + Rule Chain ──▶ Render Attack Prediction ML Model
        │  REST API (http://<PI_IP>:8080/api/...)
        │  WebSocket API (ws://<PI_IP>:8080/api/ws)
        ▼
ThinQGuard Flutter Mobile App (Android)
```

- **ThingsBoard Edge is the source of truth**: stores device info, telemetry, and the Attack Prediction output saved by your ThingsBoard Rule Chain (from your Render-deployed model).
- **Real-time updates**: subscribes to live telemetry and attributes via ThingsBoard's `/api/ws` WebSocket API.
- **Demo Preview Mode**: lets you explore the app UI immediately without a running ThingsBoard Edge server.

---

## 2. Attack Prediction Visibility

When your ThingsBoard Rule Chain calls the Render model and saves the prediction result on a device (as telemetry or attributes), ThinQGuard automatically reads it from ThingsBoard and displays it on:
- **Dashboard**: overall Attack Prediction status banner + per-device prediction row.
- **Devices**: prediction summary on each device entry.
- **Device Details**: dedicated Attack Prediction card with confidence & timestamp.

Auto-detected keys include `attack_prediction`, `prediction`, `attack_type`, `attack_detected`, `is_attack`, `attack`, `threat`, and `anomaly` (with confidence keys like `attack_confidence`, `confidence`, `probability`). You can also specify an exact key name in **Settings → Attack Prediction Key**.

---

## 3. Setup & Run

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter run
```

> `android/app/src/main/AndroidManifest.xml` enables `android:usesCleartextTraffic="true"` so Android can connect to `http://<PI_IP>:8080` and `ws://<PI_IP>:8080` on your local Wi-Fi network.

---

## 4. Testing with Python Simulated IoT Devices (MQTT)

```bash
pip install paho-mqtt
```

```python
import json
import math
import random
import time
import paho.mqtt.client as mqtt

BROKER_HOST = "192.168.1.100"
BROKER_PORT = 1883

DEVICES = [
    {"name": "LivingRoom-Sensor", "token": "YOUR_DEVICE_1_ACCESS_TOKEN", "base_temp": 23.0},
    {"name": "Garage-Node", "token": "YOUR_DEVICE_2_ACCESS_TOKEN", "base_temp": 18.5},
]

clients = []
for dev in DEVICES:
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=dev["name"])
    client.username_pw_set(dev["token"])
    client.connect(BROKER_HOST, BROKER_PORT, keepalive=60)
    client.loop_start()
    clients.append((dev, client))

step = 0
try:
    while True:
        for dev, client in clients:
            payload = {
                "temperature": round(dev["base_temp"] + math.sin(step * 0.3) * 1.8 + random.uniform(-0.2, 0.2), 2),
                "humidity": round(52.0 + math.cos(step * 0.2) * 5.0 + random.uniform(-0.5, 0.5), 2),
                "voltage": round(3.30 + random.uniform(-0.04, 0.04), 3),
            }
            client.publish("v1/devices/me/telemetry", json.dumps(payload), qos=1)
        step += 1
        time.sleep(3)
except KeyboardInterrupt:
    pass
finally:
    for _, client in clients:
        client.loop_stop()
        client.disconnect()
```
