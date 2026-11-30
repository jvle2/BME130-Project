clear; clc; close all;

%% 1. Sensor Mode Selection Prompt
fprintf('=== Select Biometric Sensor Mode ===\n');
fprintf('  1: PPG Heart Rate Monitor (ADS1115 A0)\n');
fprintf('  2: Body Temperature Tracker (ADS1115 A1 - Thermistor)\n');
sensorMode = input('Enter 1 or 2: ');

if ~(isequal(sensorMode, 1) || isequal(sensorMode, 2))
    error('Invalid selection! Please run the script again and enter 1 or 2.');
end

if sensorMode == 1
    expectedPrefix = "PPG";
    sensorTitle    = "PPG";
else
    expectedPrefix = "TEMP";
    sensorTitle    = "Body Temperature";
end

%% 2. Configuration (COM8, Capped at 9600 Baud, ADS1115)
portName = "COM8";
baudRate = 9600;
fs = 120;                % Matches 8333 us interval in Arduino (~120 Hz)
windowSec = 10;          % Rolling live window width (seconds)
windowSamples = fs * windowSec;

% ADS1115 Scale Factor (0.0001875 for GAIN_TWOTHIRDS)
voltsPerBit = 0.0001875;

%% 3. Open Serial Connection Safely & Command Arduino Mode
try
    s = serialport(portName, baudRate, "Timeout", 5);
catch ME
    error("COM8 is locked! Close the Arduino IDE Serial Monitor/Plotter, or unplug/replug the USB cable.\nDetails: %s", ME.message);
end

setDTR(s, true);
configureTerminator(s, "CR/LF");

disp("Waiting 2 seconds for Arduino bootloader to finish...");
pause(2.0);              % Wait for full Arduino reboot before sending command

% Send mode command ('1' or '2') and confirm Arduino switched
writeline(s, num2str(sensorMode));
pause(0.15);
flush(s);
readline(s);             % Discard partial line and sync cleanly to next newline

%% 4. Set Up Live Scrolling Plot (Close Window 'X' to Stop)
figLive = figure('Name', sprintf('Live ADS1115 %s Stream (Close Window [X] to Stop)', sensorTitle));

chunkSize = fs * 60;
rawADC = nan(chunkSize, 1);

hPlot = plot(nan, nan, 'b-', 'LineWidth', 1.5);
xlabel('Time (s)');
ylabel('ADS1115 Raw Count (16-bit)');
title(sprintf('Streaming %s — Close this window (X) to stop and analyze', sensorTitle));
xlim([0 windowSec]);
grid on;
drawnow;

%% 5. Continuous Capture Loop (Runs Until Live Window Is Closed)
fprintf('Recording %s started! Hold sensor steady, then close the Figure window (X) to stop...\n', sensorTitle);
i = 0;
lastValid = 0;
tic;

while isvalid(figLive)
    rawLine = readline(s);

    if (isstring(rawLine) || ischar(rawLine)) && strlength(rawLine) > 0
        parts = split(strtrim(rawLine), ",");
        if numel(parts) == 2 && parts(1) == expectedPrefix
            val = str2double(parts(2));
        else
            val = NaN;
        end
    else
        val = NaN;
    end

    i = i + 1;

    if i > length(rawADC)
        rawADC = [rawADC; nan(chunkSize, 1)]; %#ok<AGROW>
    end

    if ~isnan(val)
        rawADC(i) = val;
        lastValid = val;
    else
        rawADC(i) = lastValid;
    end

    if mod(i, 5) == 0
        if ~isvalid(figLive), break; end

        startIdx = max(1, i - windowSamples + 1);
        idxRange = startIdx:i;
        tWindow = (idxRange - 1) / fs;
        yWindow = rawADC(idxRange);

        set(hPlot, 'XData', tWindow, 'YData', yWindow);

        yMin = min(yWindow);
        yMax = max(yWindow);
        pad = max(50, 0.2 * (yMax - yMin));
        ylim([yMin - pad, yMax + pad]);

        if tWindow(end) > windowSec
            xlim([tWindow(end) - windowSec, tWindow(end)]);
        end

        drawnow limitrate;
    end
end

elapsedTime = toc;
clear s;

rawADC = rawADC(1:i);
totalSamples = length(rawADC);

actualFs = totalSamples / elapsedTime;
fprintf('Stopped! Recorded %d samples in %.2f s (Effective rate: %.1f Hz)\n', ...
    totalSamples, elapsedTime, actualFs);
timeVecActual = (0:totalSamples-1)' / actualFs;

%% 6. Call Selected Analysis Function
if sensorMode == 1
    PPG(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs);
else
    BodyTemp(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs);
end

%% ========================================================================
%  FUNCTION 1: PPG Analysis
%  ========================================================================
function PPG(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs)
    if length(rawADC) < round(12 * fs)
        error("Please record at least 12 seconds so the PPG sensor can settle cleanly.");
    end

    % Convert ADS1115 Counts to Millivolts & Apply Smooth PPG Filter (0.7–3.5 Hz)
    voltage = rawADC * voltsPerBit;
    voltageCentered = voltage - mean(voltage);

    nyquist = actualFs / 2;
    [b_bp, a_bp] = butter(4, [0.7 3.5] / nyquist, 'bandpass');
    sigClean_mV = filtfilt(b_bp, a_bp, voltageCentered) * 1000;

    % Find the Quietest 10-Second Window (Skipping First 8s Startup Settling)
    winLen = round(10 * actualFs);
    searchStart = min(round(8 * actualFs), length(sigClean_mV) - winLen);
    searchStart = max(1, searchStart);

    bestStart = searchStart;
    minRange = inf;

    for k = searchStart : round(actualFs) : (length(sigClean_mV) - winLen + 1)
        seg = sigClean_mV(k : k + winLen - 1);
        segRange = prctile(seg, 95) - prctile(seg, 5);
        if segRange > 0.2 && segRange < minRange
            minRange = segRange;
            bestStart = k;
        end
    end
    bestIdx = bestStart : (bestStart + winLen - 1);

    % Stricter peak rules: min 0.50s apart (<= 120 BPM) & high prominence
    minPeakDist = round(0.50 * actualFs);
    [pks, locs] = findpeaks(sigClean_mV(bestIdx), ...
        'MinPeakDistance', minPeakDist, ...
        'MinPeakProminence', 0.75 * std(sigClean_mV(bestIdx)));

    if length(locs) >= 2
        bpm = 60 / median(diff(locs) / actualFs);
    else
        bpm = NaN;
    end

    % Plot Raw, Full Filtered, and Zoomed Clean Pulse Window
    figure('Name', 'PPG Pulse Analysis');

    subplot(3,1,1);
    plot(timeVecActual, voltage, 'k');
    title(sprintf('ADS1115 Raw Voltage (%.1f s)', elapsedTime));
    ylabel('Voltage (V)');
    grid on;

    subplot(3,1,2);
    plot(timeVecActual, sigClean_mV, 'r');
    title('Full Filtered Signal (0.7–3.5 Hz Smooth PPG Bandpass)');
    ylabel('Amplitude (mV)');
    grid on;

    subplot(3,1,3);
    plot(timeVecActual(bestIdx), sigClean_mV(bestIdx), 'b', 'LineWidth', 1.5); hold on;
    plot(timeVecActual(bestIdx(locs)), pks, 'ro', 'MarkerFaceColor', 'r');
    if ~isnan(bpm)
        title(sprintf('Auto-Zoomed Clean Pulse Window — Estimated Heart Rate: %.1f BPM', bpm));
    else
        title('Auto-Zoomed Clean Pulse Window');
    end
    xlabel('Time (s)');
    ylabel('Pulse (mV)');
    grid on;
end

%% ========================================================================
%  FUNCTION 2: Body Temperature Analysis (Calibrated 5V NTC Thermistor)
%  ========================================================================
function BodyTemp(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs)
    if length(rawADC) < round(6 * fs)
        error("Please record at least 6 seconds for Body Temperature.");
    end

    % Trim first 4.0 seconds so mode-switch zero samples don't squash the plot
    trimIdx = max(1, round(4.0 * actualFs)) : length(rawADC);
    rawADC = rawADC(trimIdx);
    timeVecActual = timeVecActual(trimIdx);

    % Voltage Divider & Calibrated NTC Thermistor Parameters (for 5V rail)
    Vcc     = 5.0;      % Thermistor divider wired to 5V
    R_fixed = 10000;    % Potentiometer maxed out = 10,000 Ohms (5V side)
    R0      = 14500;    % Calibrated so 3.09V at room air = ~72 F (22 C)
    T0_K    = 298.15;   % 25 C in Kelvin
    Beta    = 3950;     % Standard Beta constant

    % Convert ADC Counts -> Voltage -> Thermistor Resistance (GND-side divider)
    voltage = rawADC * voltsPerBit;
    voltage = min(max(voltage, 0.001), Vcc - 0.001);
    R_therm = R_fixed ./ (Vcc ./ voltage - 1);

    % Steinhart-Hart Beta Equation -> Celsius & Fahrenheit
    tempK = 1 ./ ( (1 / T0_K) + (1 / Beta) * log(R_therm / R0) );
    tempC_raw = tempK - 273.15;

    % Zero-Phase Lowpass Filter (0.5 Hz cutoff)
    nyquist = actualFs / 2;
    [b_lp, a_lp] = butter(2, 0.5 / nyquist, 'low');
    tempC_smooth = filtfilt(b_lp, a_lp, tempC_raw);
    tempF_smooth = tempC_smooth * 9/5 + 32;

    % Average the final 25% of the recording once warmed against skin
    settleIdx = max(1, round(0.75 * length(tempC_smooth))) : length(tempC_smooth);
    settledC = median(tempC_smooth(settleIdx));
    settledF = median(tempF_smooth(settleIdx));

    fprintf('Settled Temperature: %.2f °C (%.2f °F)\n', settledC, settledF);

    % Plot Divider Voltage, Celsius, and Fahrenheit
    figure('Name', 'Body Temperature Analysis');

    subplot(3,1,1);
    plot(timeVecActual, voltage, 'k');
    title(sprintf('ADS1115 Thermistor Voltage (%.1f s)', elapsedTime));
    ylabel('Voltage (V)');
    grid on;

    subplot(3,1,2);
    plot(timeVecActual, tempC_raw, 'Color', [0.65 0.65 0.65]); hold on;
    plot(timeVecActual, tempC_smooth, 'r', 'LineWidth', 1.5);
    title(sprintf('Body / Skin Temperature (°C) — Settled: %.2f °C', settledC));
    ylabel('Temp (°C)');
    legend('Raw', 'Smoothed (0.5 Hz Lowpass)', 'Location', 'best');
    grid on;

    subplot(3,1,3);
    plot(timeVecActual, tempF_smooth, 'b', 'LineWidth', 1.5);
    title(sprintf('Body / Skin Temperature (°F) — Settled: %.2f °F', settledF));
    xlabel('Time (s)');
    ylabel('Temp (°F)');
    grid on;
end
