#include <Wire.h>
#include <Adafruit_ADS1X15.h>

Adafruit_ADS1115 ads;

const unsigned long SAMPLE_INTERVAL_US = 8333; // ~120 Hz (safe for 6-digit numbers at 9600 baud)
unsigned long lastSampleTime = 0;

// Pinouts for Arduino
// ADS1115 SCL = A5
// ADS1115 SDA = A4

const int BTN_PIN      = 2; // Mode button (wired to GND, uses internal pull-up)
const int LED_PPG_PIN  = 8; // Indicator LED for Mode 1: PPG (A0)
const int LED_TEMP_PIN = 9; // Indicator LED for Mode 2: Body Temp / Thermistor (A1)

// 1 = PPG (A0), 2 = Body Temp (A1)
int currentMode = 1;

// Button debounce state
int lastReading = HIGH;
int stableBtnState = HIGH;
unsigned long lastDebounceTime = 0;
const unsigned long DEBOUNCE_DELAY_MS = 50;

void updateModeLEDs() {
  if (currentMode == 1) {
    digitalWrite(LED_PPG_PIN, HIGH);
    digitalWrite(LED_TEMP_PIN, LOW);
  } else {
    digitalWrite(LED_PPG_PIN, LOW);
    digitalWrite(LED_TEMP_PIN, HIGH);
  }
}

void setup() {
  Serial.begin(9600);

  pinMode(BTN_PIN, INPUT_PULLUP);
  pinMode(LED_PPG_PIN, OUTPUT);
  pinMode(LED_TEMP_PIN, OUTPUT);
  updateModeLEDs();

  if (!ads.begin(0x48)) {
    // Blink onboard LED rapidly if ADS1115 wiring (SDA/SCL/VDD/GND) has an issue
    pinMode(LED_BUILTIN, OUTPUT);
    while (1) {
      digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN));
      delay(100);
    }
  }

  // GAIN_TWOTHIRDS = +/- 6.144V range (0.1875 mV per bit) — safe for 0-5V signals
  ads.setGain(GAIN_TWOTHIRDS);

  // Speed up ADS1115 internal conversion rate so I2C read doesn't bottleneck the loop
  ads.setDataRate(RATE_ADS1115_250SPS);

  lastSampleTime = micros();
}

void loop() {
  // Check mode button press (active LOW)
  int reading = digitalRead(BTN_PIN);
  if (reading != lastReading) {
    lastDebounceTime = millis();
  }
  if ((millis() - lastDebounceTime) >= DEBOUNCE_DELAY_MS) {
    if (reading != stableBtnState) {
      stableBtnState = reading;
      if (stableBtnState == LOW) {
        currentMode = (currentMode == 1) ? 2 : 1;
        updateModeLEDs();
      }
    }
  }
  lastReading = reading;

  // Sample active channel at ~120 Hz
  unsigned long currentTime = micros();

  if (currentTime - lastSampleTime >= SAMPLE_INTERVAL_US) {
    lastSampleTime += SAMPLE_INTERVAL_US;

    if (currentMode == 1) {
      int16_t adc0 = ads.readADC_SingleEnded(0); // Read A0 (PPG)
      Serial.print("PPG,");
      Serial.println(adc0);
    } else {
      int16_t adc1 = ads.readADC_SingleEnded(1); // Read A1 (Thermistor)
      Serial.print("TEMP,");
      Serial.println(adc1);
    }
  }
}

