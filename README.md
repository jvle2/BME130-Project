# BME130-Project
Arduino based PPG Design compared to a Commercial design

# File Guide
- Main File: 'FinalProject_Script.m'
- Supplementary: 'RateAnalysis.m' (analyzes a saved CSV from the main script)

Requirements for replicating device
Arduino: 
- <Adafruit_ADS1X15.h> (found inside Arduino Library. Could use public Github repository as well)
- ADS115 module
- Photocell
- Arduino Microcontroller (Prefered: Arduino R3) with USB Cable
- Potentiometers or Resistors

Competing Medical Device: DFRobot SEN0203 Sensor

MATLAB
- Must use MATLAB 2025 Version (Downloadable, not from website)
- Arduino Support Package (if MATLAB does not support Arduino)

Important Pinouts for Arduino
- PPG LED = D8
- Body Temp LED = D9
- Button = D2
- SDA = A4
- SCL = A5
- Thermistor PPG = A0 (of ADS115) 
- SEN0203 = A1 (of ADS115) 

(PCB Design will be produced if requested) 

