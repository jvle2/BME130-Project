#include <Wire.h>
#include <Adafruit_ADS1X15.h>

Adafruit_ADS1115 ads;

const unsigned long SAMPLE_INTERVAL_US = 8333; // ~120 Hz sampling rate
unsigned long lastSampleTime = 0;

// Pinouts for Arduino
// ADS1115 SCL = A5
// ADS1115 SDA = A4
const int BTN_PIN = 2;          // Mode button (wired to GND, uses internal pull-up)
const int LED_PPG1_PIN = 8;     // Indicator LED for Mode 1: Original PPG (ADS1115 A0)
const int LED_SEN0203_PIN = 9;  // Indicator LED for Mode 2: SEN0203 Heart Rate (ADS1115 A1)

// 1 = Original PPG (A0), 2 = SEN0203 (A1)
int currentMode = 1;

// Button debounce state
int lastReading = HIGH;
int stableBtnState = HIGH;
unsigned long lastDebounceTime = 0;
const unsigned long DEBOUNCE_DELAY_MS = 50;

void updateModeLEDs() {
  if (currentMode == 1) {
    digitalWrite(LED_PPG1_PIN, HIGH);
    digitalWrite(LED_SEN0203_PIN, LOW);
  } else {
    digitalWrite(LED_PPG1_PIN, LOW);
    digitalWrite(LED_SEN0203_PIN, HIGH);
  }
}

void setup() {
  // Increased to 9600 baud to prevent serial buffer delays at 120 Hz
  Serial.begin(9600);
  
  pinMode(BTN_PIN, INPUT_PULLUP);
  pinMode(LED_PPG1_PIN, OUTPUT);
  pinMode(LED_SEN0203_PIN, OUTPUT);
  updateModeLEDs();

  if (!ads.begin(0x48)) {
    // Blink onboard LED rapidly if ADS1115 wiring (SDA/SCL/VDD/GND) has an issue
    pinMode(LED_BUILTIN, OUTPUT);
    while (1) {
      digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN));
      delay(100);
    }
  }

  // GAIN_TWOTHIRDS = +/- 6.144V range (0.1875 mV per bit) — safe for 0-5V SEN0203 analog output
  ads.setGain(GAIN_TWOTHIRDS);
  
  // 250 SPS ensures conversion finishes well within the 8.33 ms loop window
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
      int16_t adc0 = ads.readADC_SingleEnded(0); // Read A0 (Original PPG)
      Serial.print("PPG_Made,");
      Serial.println(adc0);
    } else {
      int16_t adc1 = ads.readADC_SingleEnded(1); // Read A1 (SEN0203 Analog Output)
      Serial.print("PPG_Commercial,");
      Serial.println(adc1);
    }
  }
}
