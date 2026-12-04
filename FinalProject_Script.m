clear; clc; close all;

%% 1. Sensor Mode Selection Prompt
fprintf('=== Select Biometric Sensor Mode ===\n');
fprintf('  1: PPG_Made Heart Rate Monitor (ADS1115 A0)\n');
fprintf('  2: PPG_Commercial SEN0203 Monitor (ADS1115 A1)\n');
fprintf('  3: Filter a Saved ExPPG CSV File, .csv or .mat (No Arduino Needed)\n');
sensorMode = str2double(input('Enter 1, 2, or 3: ','s'));

if ~(isequal(sensorMode, 1) || isequal(sensorMode, 2) || isequal(sensorMode, 3))
    error('Invalid selection! Please run the script again and enter 1, 2, or 3.');
end

%Match the commercial/built sensor's output label / title the live plot 
if sensorMode == 1
    expectedPrefix = "PPG_Made";
    sensorTitle    = "PPG Made (A0)";
elseif sensorMode == 2
    expectedPrefix = "PPG_Commercial";
    sensorTitle    = "PPG Commercial - SEN0203 (A1)";
end 

%% 2. Configuration (COM8, 9600 Baud, ADS1115)
portName = "COM8";
baudRate = 9600;         % Permanently matched to Serial.begin(9600) in Arduino
fs = 120;                % Matches 8333 us interval in Arduino (~120 Hz)
windowSec = 10;          % Rolling live window width (seconds)
windowSamples = fs * windowSec;

% ADS1115 Scale Factor (0.0001875 for GAIN_TWOTHIRDS)
voltsPerBit = 0.0001875;

%% 2b. Mode 3: Filter a saved ExPPG CSV or .mat File 
if sensorMode == 3
    [file, path] = uigetfile({'*.csv;*.mat'},'Select a Saved ExPPG CSV or MAT File'); %Creates Pop-Up for user to select from their file explorer, only displays .mat and .csv file types 
    if isequal(file, 0) || isequal(path, 0)
        error('No file selected. Please run the script again.');
    end

    [~, ~, ext] = fileparts(file);
    if strcmpi(ext, '.mat')
        % .mat file: must contain the variables Time_s and Raw_ADC_Count (same names as the CSV columns)
        matData = load(fullfile(path, file));
        if ~isfield(matData, 'Time_s') || ~isfield(matData, 'Raw_ADC_Count')
            error('The .mat file must contain the variables Time_s and Raw_ADC_Count.'); %Only pulls data if .mat file has the correct variables 
        end
        timeVecActual = matData.Time_s(:);       % (:) forces a column vector
        rawADC = matData.Raw_ADC_Count(:);
    else
    %Pulls timestamps/raw ADC data from the csv.file 
        csvData = readtable(fullfile(path, file));
        timeVecActual = csvData.Time_s;
        rawADC = csvData.Raw_ADC_Count;
    end

    % Measure the true sampling rate from the file 
    actualFs = 1 / median(diff(timeVecActual));

    % Trim finger placement (start) and removal (end) artifacts BEFORE filtering
    trimStartSec = 10;
    trimEndSec   = 4;
    keepIdx = (timeVecActual >= trimStartSec) & ...
              (timeVecActual <= timeVecActual(end) - trimEndSec);
    rawADC = rawADC(keepIdx); %Keep only the raw ADC counts that fall within the trim range
    timeVecActual = timeVecActual(keepIdx); %Keep only the corresponding time stamps of the ADC counts 
    elapsedTime = timeVecActual(end) - timeVecActual(1); %Length of the trimmed recording 

    fprintf('Loaded %s: %.1f Hz sampling rate, analyzing %.1f s to %.1f s\n', ... %Displays sample rate and time range being analyzed 
        file, actualFs, timeVecActual(1), timeVecActual(end));

    % Same 0.7-3.5 Hz bandpass analysis as live Mode 1
    PPG(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, actualFs, "ExPPG Saved CSV", 1);
    return;
end

%% 3. Open Serial Connection Safely & Sync Stream
try
    s = serialport(portName, baudRate, "Timeout", 5);
catch ME
    error("COM8 is locked! Close the Arduino IDE Serial Monitor/Plotter, or unplug/replug the USB cable.\nDetails: %s", ME.message);
end

setDTR(s, true);
configureTerminator(s, "CR/LF");

disp("Waiting 2 seconds for Arduino bootloader to finish...");
pause(2.0);              % Wait for full Arduino reboot

% Remind user to ensure physical mode button matches selection
fprintf('>>> Make sure the physical mode button/LED on the Arduino is set to Mode %d (%s)! <<<\n', ...
    sensorMode, expectedPrefix);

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
    rawLine = readline(s); %Read one line of data from Arduino 

    if (isstring(rawLine) || ischar(rawLine)) && strlength(rawLine) > 0
        parts = split(strtrim(rawLine), ","); %Split raw data into expected data label and data value 
        if numel(parts) == 2 && parts(1) == expectedPrefix
            val = str2double(parts(2));
        else
         %Remove any lines that are the wrong label, blank, unreadable, etc. 
            val = NaN;
        end
    else
        val = NaN;
    end

    i = i + 1;

    if i > length(rawADC)
        rawADC = [rawADC; nan(chunkSize, 1)]; %#ok<AGROW>
    end
    
    %Store valid reading, repeat the last valid reading if previous reading was invalid 
    if ~isnan(val)
        rawADC(i) = val;
        lastValid = val;
    else
        rawADC(i) = lastValid;
    end
    %Update live plot every 5  samples 
    if mod(i, 5) == 0
        if ~isvalid(figLive), break; end

        startIdx = max(1, i - windowSamples + 1);
        idxRange = startIdx:i;
        tWindow = (idxRange - 1) / fs; %Convert sample numbers to seconds 
        yWindow = rawADC(idxRange);    %Corresponding ADC values on y-axis 

        set(hPlot, 'XData', tWindow, 'YData', yWindow);
        
        yMin = min(yWindow);
        yMax = max(yWindow);
        pad = max(50, 0.2 * (yMax - yMin));
        ylim([yMin - pad, yMax + pad]); %Fits the y-axis to the live plot 

        if tWindow(end) > windowSec
            xlim([tWindow(end) - windowSec, tWindow(end)]); %Fits the x-axis to move with changing time 
        end

        drawnow limitrate;
    end
end

elapsedTime = toc;
clear s;

rawADC = rawADC(1:i);
totalSamples = length(rawADC);

actualFs = totalSamples / elapsedTime; %Calculates actual sample rate from the live data 
fprintf('Stopped! Recorded %d samples in %.2f s (Effective rate: %.1f Hz)\n', ...
    totalSamples, elapsedTime, actualFs);
timeVecActual = (0:totalSamples-1)' / actualFs;

%% 6. Run PPG Analysis First (So You Can Review the Data)
PPG(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs, sensorTitle, sensorMode);
drawnow; % Force analysis figure to render completely before showing pop-up

%% 7. Optional CSV Export with Custom Naming
saveChoice = questdlg('Review the Pulse Analysis plot. Would you like to save this raw data to a .csv file?', ...
    'Save Raw PPG Data', 'Yes', 'No', 'Yes');

if strcmp(saveChoice, 'Yes')
    % Default suggested name with sensor mode and timestamp
    timestamp = char(datetime('now', 'Format', 'yyyy-MM-dd_HH-mm-ss'));
    defaultName = sprintf('%s_%s', expectedPrefix, timestamp);

    % Prompt user to type a custom file name
    nameAnswer = inputdlg({'Enter a custom file name (without .csv):'}, ...
        'Name CSV File', [1 55], {defaultName});

    if isempty(nameAnswer)
        fprintf('CSV save canceled by user.\n');
    else
        customName = strtrim(nameAnswer{1});
        if isempty(customName)
            customName = defaultName;
        end
        % Ensure .csv extension is present
        if ~endsWith(customName, '.csv', 'IgnoreCase', true)
            customName = [customName, '.csv'];
        end

        % Choose folder location
        [file, path] = uiputfile('*.csv', 'Choose Save Location', customName);

        if isequal(file, 0) || isequal(path, 0)
            fprintf('CSV save canceled by user.\n');
        else
            fullFilePath = fullfile(path, file);
            rawVoltage = rawADC * voltsPerBit;
            exportTable = table(timeVecActual, rawADC, rawVoltage, ...
                'VariableNames', {'Time_s', 'Raw_ADC_Count', 'Voltage_V'});
            writetable(exportTable, fullFilePath);
            fprintf('Data successfully saved to: %s\n', fullFilePath);
        end
    end
end

%% ========================================================================
%  FUNCTION: PPG Pulse Analysis
%  Mode 1 (PPG_Made): Applies 0.7–3.5 Hz Bandpass Filter
%  Mode 2 (SEN0203):  Bypasses digital filter (uses sensor's hardware output)
%  Mode 3 (Saved .mat/.csv file): Applies same filtering protocol as Mode 1 
%  ========================================================================
function PPG(rawADC, timeVecActual, actualFs, elapsedTime, voltsPerBit, fs, sensorTitle, sensorMode)
    if length(rawADC) < round(12 * fs)
        error("Please record at least 12 seconds so the PPG sensor can settle cleanly."); %Only runs filter analysis if there is enough clean live data 
    end

    % Convert ADS1115 Counts to Volts & Remove DC Offset
    voltage = rawADC * voltsPerBit;
    voltageCentered = voltage - mean(voltage);

    if sensorMode == 1
        % Mode 1: Apply Smooth Digital PPG Bandpass Filter (0.7–3.5 Hz)
        nyquist = actualFs / 2;
        [b_bp, a_bp] = butter(4, [0.7 3.5] / nyquist, 'bandpass');
        sigClean_mV = filtfilt(b_bp, a_bp, voltageCentered) * 1000;
        midPlotTitle = 'Full Filtered Signal (0.7–3.5 Hz Smooth PPG Bandpass)';
    elseif sensorMode == 2 
        % Mode 2 (SEN0203): Hardware already filters signal; only DC-center & scale to mV
        sigClean_mV = voltageCentered * 1000;
        midPlotTitle = 'Hardware-Filtered Signal (DC-Centered, Digital Filter Bypassed)';
    end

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

    % Plot Raw, Processed, and Zoomed Clean Pulse Window
    figure('Name', sprintf('%s — Pulse Analysis', sensorTitle));

    subplot(3,1,1);
    plot(timeVecActual, voltage, 'k');
    title(sprintf('%s — ADS1115 Raw Voltage (%.1f s)', sensorTitle, elapsedTime));
    ylabel('Voltage (V)');
    grid on;

    subplot(3,1,2);
    plot(timeVecActual, sigClean_mV, 'r');
    title(midPlotTitle);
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
