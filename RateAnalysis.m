%% RateAnalysis.m  (THIS IS A SUPPLEMENTARY FILE - The main file is FinalProject_Script.m)
% This script loads a saved CSV from the script and labels each part of the recording as Resting, Elevated/Exercising, or Abnormal, using a sliding-window heart rate (peak detection), an FFT cross-check, and inter-beat-interval (IBI) variability.

clear; clc; close all;

%% 1. ESTABLISHING USER SETTINGS -------------------------------------------------------------------------------------------------------------------
csvFile = 'ExPPG_ADS115_1.csv';   % The file used to analyze
sensorMode = 1;                   % 1 = PPG_Made (apply digital bandpass), 2 = SEN0203 (hardware-filtered)
winSec = 10;                      % Length of window (s): Long enough for ~10+ beats
stepSec = 2;                      % Window steps (s)
trimEndSec = 4;                   % Remove the last 4 seconds

% Thresholds (BPM values: standard adult reference ranges)
restHigh  = 100;        % >100 BPM = Range for Tachycardia (> normal resting)
restLow   = 60;         % <60 BPM = Range for Bradycardia
cvLimit   = 0.25;       % If IBI coefficient of variation is above this then its an irregular rhythm
jumpLimit = 30;         % BPM can change between windows that is absurdly fast
minBeats  = 5;          % If fewer beats are detected than this then the signal is unreliable
settleSec = 10;         % Discard 10 seconds at the start (to settle the sensor/filter)

%% 2. LOADING THE DATA -------------------------------------------------------------------------------------------------------------------
T = readtable(csvFile);
t = T.Time_s;
v = T.Voltage_V;

% SEN0203 files begin with zeros while the sensor starts up: trim them
firstGood = find(v > 0, 1, 'first');
t = t(firstGood:end) - t(firstGood);
v = v(firstGood:end);

% Working sampling rate from the timestamps (Don't assume 120 Hz): The rate is 9600 baud serial limits
fs = 1 / median(diff(t));
fprintf('Effective sampling rate: %.1f Hz, duration: %.1f s\n', fs, t(end));

%% 3. THE FILTER -------------------------------------------------------------------------------------------------------------------
vc = v - mean(v);                           % remove DC offset
if sensorMode == 1
    % The 4th-order Butterworth bandpass (zero-phase), 0.7-3.5 Hz (42-210 BPM)
    [b, a] = butter(4, [0.7 3.5] / (fs/2), 'bandpass');
    sig = filtfilt(b, a, vc) * 1000;        % mV
else
    sig = vc * 1000;                        % Already filtered hardware
end

% This discards the startup transient. Without this, settled artifacts can read as a false "abnormal" heart rate (ex: 105, 100, 49 BPM in the first windows of ExPPG_ADS115_2.csv before the signal has a chance to stabilize near 70 BPM).
settleIdx = round(settleSec * fs) + 1;
sig = sig(settleIdx:end);
t = t(settleIdx:end) - t(settleIdx);
endIdx = numel(sig) - round(trimEndSec * fs);
sig = sig(1:endIdx);
t = t(1:endIdx);

%% 4. ANALYSIS USING THE SLIDING-WINDOW -------------------------------------------------------------------------------------------------------------------
win = round(winSec * fs);
step = round(stepSec * fs);
starts = 1:step:(numel(sig) - win + 1);
nW = numel(starts);

tc = (starts + win/2) / fs;                % Times of the window center (s)
bpmPk = nan(1, nW);                        % Peak detection heart rate
bpmFFT = nan(1, nW);                       % FFT heart rate (cross-check)
sdnn = nan(1, nW);                         % Standard deviation of IBI (ms)
rmssd = nan(1, nW);                        % HRV Successive-Difference (ms)
cv = nan(1, nW);                           % Variability of IBI (unitless)

for k = 1:nW
    seg = sig(starts(k) : starts(k) + win - 1);

    % --------- Method 1: Detecting the peak. 0.3s min spacing allows up to 200 BPM ---------
    [~, locs] = findpeaks(seg, 'MinPeakDistance', round(0.3 * fs), ...
                          'MinPeakProminence', 0.5 * std(seg));
    ibi = diff(locs) / fs;                                 % Intervals in the inter-beat (s)
    if numel(locs) >= minBeats
        bpmPk(k) = 60 / median(ibi);
        sdnn(k)  = std(ibi) * 1000;
        rmssd(k) = sqrt(mean(diff(ibi).^2)) * 1000;
        cv(k)    = std(ibi) / mean(ibi);
    end

    % --------- Method 2: FFT. Dominant frequency in the 0.7-3.5 Hz band ---------
    N  = 2^nextpow2(win * 4);                             % Clearer resolution from zero-pad
    Y  = abs(fft((seg(:) - mean(seg)) .* hann(win), N));
    f  = (0:N-1) * fs / N;
    band = f>=0.7 & f<=3.5;
    Yband = Y(band);
    fband = f(band);

    if isempty(Yband)
        bpmFFT(k) = NaN;
    else
        [~, iMax] = max(Yband);
        bpmFFT(k) = fband(iMax) * 60;
    end
    
end

%% 5. CLASSIFYING EACH WINDOW -------------------------------------------------------------------------------------------------------------------
% Number codes: 0 = Unreliable, 1 = Resting, 2 = Elevated/Exercising, 3 = Abnormal
state = zeros(1, nW);
for k = 1:nW
    if isnan(bpmPk(k))
        state(k) = 0;                                                              % Not enough beats
    elseif cv(k) > cvLimit
        state(k) = 3;                                                              % Rhythm is irregular 
    elseif bpmPk(k) < restLow
        state(k) = 3;                                                              % Lower than normal range
    elseif k > 1 && ~isnan(bpmPk(k-1)) && abs(bpmPk(k) - bpmPk(k-1)) > jumpLimit
        state(k) = 3;                                                              % Sudden peak (jump)
    elseif bpmPk(k) > restHigh
        state(k) = 2;                                                              % Elevation (exercise)
    else
        state(k) = 1;                                                              % Resting
    end
end

names = {'Unreliable', 'Resting', 'Elevated/Exercising', 'Abnormal'};
for s = 0:3
    fprintf('%-20s %5.1f %% of windows\n', names{s+1}, 100 * mean(state == s));
end

%% 6. CREATING THE PLOTS -------------------------------------------------------------------------------------------------------------------
colors = [0.8 0.8 0.8; 0.6 0.9 0.6; 1.0 0.8 0.5; 1.0 0.6 0.6];

figure('Name', 'Heart Rate State Classification');

subplot(2,1,1);
plot(t, sig, 'b'); grid on;
xlabel('Time (s)'); ylabel('Amplitude (mV)');
title('Processed PPG signal');

subplot(2,1,2); hold on;
yl = [30 200];
for k = 1:nW                                                              % Each window is shaded by its state
    x0 = tc(k) - stepSec/2;
    patch([x0 x0+stepSec x0+stepSec x0], [yl(1) yl(1) yl(2) yl(2)], ...
          colors(state(k)+1, :), 'EdgeColor', 'none', 'FaceAlpha', 0.6);
end

h1 = plot(tc, bpmPk,  'k-o', 'LineWidth', 1.5);
h2 = plot(tc, bpmFFT, 'b--', 'LineWidth', 1.2);
yline(restHigh, 'r:'); yline(restLow, 'r:');
ylim(yl); grid on;
xlabel('Time (s)'); ylabel('Heart rate (BPM)');
title('HR over time: green = rest, orange = elevated, red = abnormal, gray = unreliable');
legend([h1 h2], {'Peak detection', 'FFT'}, 'Location', 'best');

% Agreement between the two independent HR methods (a validation metric)
ok = ~isnan(bpmPk) & ~isnan(bpmFFT);
fprintf('Mean |peak - FFT| difference: %.1f BPM\n', mean(abs(bpmPk(ok) - bpmFFT(ok))));
