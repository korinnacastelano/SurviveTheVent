function SurviveTheVent_Display()

% Tablet-display logic for our exhibit
%
% - Display uses MATLAB uifigure
% - Long text is automatically shrunk to fit its box on screen.
% - Messages sent and received are printed in the Command Window
% - Status bars (armor/health/air/food) at the bottom start empty and fill
%   up as the snail gets through each stage
% - Sound: an ocean loop plays the whole time. The heartbeat, claw clangs and
%   vent sound are started by cue lines from the Pico (LUB, DUB, HIT, VENT),
%   printed at the moment each light or hit happens, so they stay in sync.
%   Sound files are in assets/sounds.
% - Play log: every finished game (age picked -> Continue after the mining
%   screen) is written to logs/play_log_<run start>.txt with its start and end
%   times, how long it took, the number of plays and the average time.
%
% PICO PROTOCOL
% - MATLAB sends one command per line (e.g. CAVE_ENTER), ending in a newline.
% - When the Pico has finished that command, it replies with a line that
%   starts with DONE (e.g. DONE or DONE:CAVE_ENTER).
% - Sound cue lines (LUB, DUB, HIT, VENT) play a sound; any other line from
%   the Pico is printed and ignored.
%
% CONNECTION BACKUP
% - At start it tries WiFi, then the USB cable (PICO_ORDER). link.py on the
%   Pico listens on both at once and replies on both, so nothing changes there.
% - If the link drops during the game (a send fails, or the Pico goes silent
%   for PICO_SILENT_S while a command is running), it switches to the other
%   connection, waits until the Pico is idle, and sends the command again.
%   Every command is safe to repeat: belts go to a fixed stop, lights are set
%   to a fixed color. If neither connection works, it keeps retrying.

clc;


    % ---------- CONSTANTS/CONFIG ----------
    FULLSCREEN = false;                   % set true on the exhibit tablet

    APP_DIR   = fileparts(mfilename('fullpath'));
    ASSET_DIR = fullfile(APP_DIR, 'assets');

    % Age buttons, in order: button 1 -> level 1, 2 -> level 2, 3 -> level 3
    AGE_LABELS = {'6 to 7', '8 to 9', '10+'};

    % Pico connection: WiFi first, the USB cable as the backup (link.py on the
    % Pico answers on both at the same time)
    USE_PICO          = true;    % false = simulate the Pico (no hardware needed)
    PICO_ORDER        = ["wifi" "usb"];          % try in this order; ["usb" "wifi"] prefers the cable
    PICO_WIFI_ADDRESS = "tcp:192.168.4.1:7777";  % the Pico's own network (join SurviveTheVent,
                                                 % password miamivice, on this tablet first),
                                                 % or the address the Pico prints: "WIFI ... port 7777"
    PICO_USB_PORT     = "";      % "" = find the Pico's cable port automatically,
                                 % or e.g. "/dev/cu.usbmodem1101" or "COM5"
    PICO_BAUD         = 115200;  % ignored by the Pico's USB port, any value works
    PICO_TIMEOUT      = 40;      % seconds to wait for DONE (RESET_ALL takes about 24 s)
    PICO_SILENT_S     = 4;       % no line at all from a busy Pico for this long = link lost
                                 % (belt moves print every 0.1 s; the longest quiet action,
                                 % the vent lights, is about 2 s)
    PICO_QUIET_S      = 3;       % after switching, wait until the Pico has been quiet this
                                 % long (so it has finished) before sending the command again
    PICO_RETRY_S      = 2;       % pause between tries when neither connection works
    PICO_SIM_DELAY    = 0.8;     % seconds to pretend the Pico is busy (simulation only)

    % Messages the display sends to the Pico
    MSG_CAVE_ENTER       = 'CAVE_ENTER';        % snail into cave, stop, light cave LEDs
    MSG_CAVE_LEDS_CHANGE = 'CAVE_LEDS_CHANGE';  % brighten/change/flash cave LEDs
    MSG_EXIT_TO_HEART    = 'MOVE_HEART_STOP';   % snail out of cave to heart stop
    MSG_HEART_BEAT       = 'HEART_LEDS_BEAT';   % flash heart LEDs like a heartbeat
    MSG_TO_CRAB          = 'MOVE_CRAB_STOP';    % snail to armor-up/crab stop
    MSG_CLAW_STRIKE      = 'CLAW_STRIKE_3';     % crab claw strikes snail 3 times
    MSG_TO_HOME          = 'MOVE_HOME_STOP';    % snail to home stop
    MSG_VENT_LEDS        = 'VENT_LEDS_ON';      % light the vent LEDs
    MSG_MINING_START     = 'MINING_START';      % light mining machine, move toward vent
    MSG_RESET            = 'RESET_ALL';         % all LEDs off, steppers to start

    % ---------- PLAY LOG ----------
    LOG_DIR = fullfile(APP_DIR, 'logs');        % one text file per run of the program

    % ---------- SOUND ----------
    SOUND_ON       = true;                      % false = no sound at all
    SOUND_DIR      = fullfile(ASSET_DIR, 'sounds');
    AMBIENT_FILE   = 'ocean.wav';               % loops for the whole exhibit
    AMBIENT_VOLUME = 0.35;                      % 0 to 1 (keep it under the effects)
    EFFECT_VOLUME  = 0.9;                       % 0 to 1 for the heartbeat, clang and vent sounds
    TICK_FILE      = 'tick.wav';                % plays as each status-bar icon fills
    TICK_VOLUME    = 0.6;                       % 0 to 1
    TICK_STEPS     = [0 2 4 7 9 12 14 16 19 21];% pitch of icon 1..10 in semitones above the file
                                                % (a rising scale); all zeros = same pitch every time
    % Pico cue line -> sound file. The Pico prints the cue at the moment it happens.
    SOUND_CUES = struct('LUB',  'lub.wav', ...  % first flash of a heartbeat
                        'DUB',  'dub.wav', ...  % second flash of a heartbeat
                        'HIT',  'clang.wav', ...% claw lands on the shell
                        'VENT', 'vent.wav');    % vent lights start
    % Simulation only (USE_PICO = false): when each cue would arrive after the
    % command is sent, in seconds, matching the Pico's timing
    SIM_CUES = struct( ...
        'HEART_LEDS_BEAT', struct('cue', {{'LUB','DUB','LUB','DUB','LUB','DUB'}}, 't', [0 1 2.5 3.5 5 6]), ...
        'CLAW_STRIKE_3',   struct('cue', {{'HIT','HIT','HIT'}},                   't', [0.45 1.05 1.65]), ...
        'VENT_LEDS_ON',    struct('cue', {{'VENT'}},                              't', 0));

    % Each stage: question-screen title, what to tell the Pico on a correct
    % answer, the title of the "correct" screen, what to tell the Pico after,
    % which status bar fills up, and whether it fills 'before' or 'after' the
    % Pico's correct-answer action ('' = no bar)
    STAGES = [ ...
        make_stage('FAR FROM HOME', {MSG_CAVE_ENTER},       'ITS FOOT!',       {},                  '',       ''); ...
        make_stage('IT''S DARK!',   {MSG_CAVE_LEDS_CHANGE}, 'BACTERIA!',       {MSG_EXIT_TO_HEART}, 'food',   'after'); ...
        make_stage('LOW OXYGEN!',   {MSG_HEART_BEAT},       'GIANT HEART!',    {MSG_TO_CRAB},       'air',    'after'); ...
        make_stage('CRAB ATTACK!',  {MSG_CLAW_STRIKE},      'ARMORED UP!',     {MSG_TO_HOME},       'armor',  'before'); ...
        make_stage('PICK A HOME',   {MSG_VENT_LEDS},        'HOME SWEET HOME', {},                  'health', 'after') ...
    ];
    FINAL_TITLE         = 'MINING!';
    FINAL_CORRECT_TITLE = 'ALL OF THEM!';

    % ---------- LOOK ----------
    % All layout numbers below are on a 1600 x 1000 design canvas (measured
    % from the TOP-left, like the mockups). It is scaled to fit the window.
    STAGE_W = 1600;  STAGE_H = 1000;
    FONT    = 'Monocraft';
    CLR = struct( ...
        'yellow', [255 255  85]/255, 'yellowShadow', [ 63  63 21]/255, ...
        'green',  [ 85 255  85]/255, 'greenShadow',  [ 21  63 21]/255, ...
        'white',  [1 1 1],           'textShadow',   [ 43  43 43]/255, ...
        'btnShadow', [63 63 63]/255, 'btnOffText',   [150 150 150]/255, ...
        'letterbox', [4 8 26]/255,   'hudShadow',    [ 62  64 74]/255);
    BTN_SLICE   = 8;      % border size of button.png, in its own pixels
    BTN_PIXEL   = 4;      % each button.png pixel is drawn 4x4 (on the design canvas)
    TAP_GUARD   = 0.7;    % seconds to ignore taps after a new screen appears

    % Status bars (HUD) along the bottom. Each bar is drawn from a pair of
    % icon strips in assets/ (<name>_full.png and <name>_empty.png, 10 icons).
    HUD_SLOTS      = 10;             % icons per bar
    HUD_SRC_PIXEL  = 5;              % the PNGs draw each art pixel as 5x5
    HUD_ART_PX     = 6.5;            % each art pixel drawn this big (design px)
    HUD_ROW_H      = 58.5;           % icon height = 9 art pixels * HUD_ART_PX
    HUD_ROW_TOP    = [790 862.5];    % top of row 1 and row 2
    HUD_FILL_PAUSE = 0.15;           % seconds between icons while a bar fills
    % One entry per bar: picture name, label, row, where the icons and label
    % go, how the label lines up, and whether the bar fills from the right
    HUD_LAYOUT = struct( ...
        'name',      {'armor', 'health', 'air',  'food'}, ...
        'label',     {'ARMOR', 'HEALTH', 'AIR',  'FOOD'}, ...
        'row',       {1,       2,        1,      2}, ...
        'stripX',    {286,     286,      860,    860}, ...
        'labelX',    {20,      20,       1410,   1410}, ...
        'labelW',    {240,     240,      180,    180}, ...
        'align',     {'right', 'right',  'left', 'left'}, ...
        'fromRight', {false,   false,    true,   true});

    % ---------- LOAD ASSETS ----------
    if ~exist('uiimage', 'file')
        error('exhibit:version', 'This exhibit needs a MATLAB version with uiimage (R2019a or newer).');
    end
    BG_IMG = imread(fullfile(ASSET_DIR, 'background.jpg'));
    [BTN_RGB, ~, BTN_ALPHA] = imread(fullfile(ASSET_DIR, 'button.png'));
    HIT_PNG = fullfile(ASSET_DIR, 'hit.png');      % fully transparent click target
    HUD_ART = load_hud_art(ASSET_DIR, {HUD_LAYOUT.name}, HUD_SRC_PIXEL);
    if ~any(strcmpi(listfonts, FONT))
        warning('exhibit:font', ['The Monocraft font is not installed, so text will use a ' ...
                 'default font and may not fit. Install the .ttf files in assets/ and restart MATLAB.']);
    end

    % Sounds: snd.ambient is the ocean loop, snd.fx.<CUE> holds two players per
    % effect (so a sound can start again before the last one has finished),
    % snd.tick holds one player per status-bar icon
    snd = load_sounds(SOUND_ON, SOUND_DIR, AMBIENT_FILE, AMBIENT_VOLUME, EFFECT_VOLUME, SOUND_CUES, ...
                      TICK_FILE, TICK_VOLUME, TICK_STEPS);
    ambientOn = false;                                     % true while the ocean loop should keep going
    soundCleaner = onCleanup(@() stop_sounds());           %#ok<NASGU> silence however we exit

    % ---------- CONNECT TO THE PICO ----------
    [pico, picoHow] = connect_pico(USE_PICO, PICO_ORDER, PICO_USB_PORT, PICO_BAUD, PICO_WIFI_ADDRESS);
    picoCleaner = onCleanup(@() release_pico());           %#ok<NASGU> frees the port however we exit

    % ---------- STATE ----------
    selection = [];       % last tapped value (set by tap callbacks)
    shownTic  = tic;      % when the current screen appeared
    busy       = false;   % true while a screen is being drawn
    needRedraw = false;   % window resized while busy
    lastSent   = '';      % last command sent to the Pico (for simulated sound cues)

    % Play log for this run (rewritten after every finished game, so it is up to
    % date even if the program is closed or crashes)
    runStart = datetime('now');
    plays    = struct('level', {}, 'started', {}, 'finished', {});
    logFile  = fullfile(LOG_DIR, ['play_log_' char(runStart, 'yyyy-MM-dd_HH-mm-ss') '.txt']);
    write_play_log(logFile, runStart, plays, AGE_LABELS);

    % What the current screen shows (redrawn from this on resize)
    ui = struct('title', '', 'titleColor', 'yellow', 'body', '', ...
                'buttons', {{}}, 'wide', false, 'isFact', false, ...
                'disabled', [], 'message', '', 'messageColor', 'yellow', ...
                'waiting', false, 'hasScreen', false);

    % Handles of what is drawn
    bgImage    = [];  bgPixels = [];  bgSize = [0 0];
    screenObjs = gobjects(0);         % everything except the background
    btnArt     = gobjects(0);  btnText = gobjects(0);  btnShade = gobjects(0);
    btnImgs    = {};                  % {i,1} normal image, {i,2} grayed-out image
    btnIsOff   = false(0);
    msgLbl     = gobjects(0);  waitLbl = gobjects(0);

    % Status bars: how many icons are full (0 to HUD_SLOTS), and their handles
    hud     = struct('armor', 0, 'health', 0, 'air', 0, 'food', 0);
    hudObjs = gobjects(0);           % everything in the HUD (kept between screens)
    hudImg  = gobjects(0);           % one icon-strip image per bar, same order as HUD_LAYOUT
    hudK    = 1;                     % screen pixels per art pixel
    hudRect = zeros(0, 4);           % where each strip sits (window pixels, from top-left)

    % ---------- BUILD THE WINDOW ----------
    fig = uifigure('Name', 'Survive the Vent', ...
                   'Position', [100 100 1200 750], ...
                   'Color', CLR.letterbox, ...
                   'AutoResizeChildren', 'off', ...
                   'CloseRequestFcn', @(~,~) close_app());
    fig.SizeChangedFcn = @(~,~) redraw_all();
    if FULLSCREEN
        fig.WindowState = 'fullscreen';
    end

    drawnow;
    redraw_all();
    start_ambient();                  % ocean sounds for the whole exhibit

    % ---------- MAIN ----------
    try
        main();
    catch ME
        if strcmp(ME.identifier, 'exhibit:closed')
            return;                         % window was closed; exit quietly
        end
        stop_sounds();
        release_pico();
        if isvalid(fig), delete(fig); end
        rethrow(ME);
    end

    function main()
        % Start the hardware from a known state
        reset_exhibit();

        % Play Again comes back to welcome screen
        while true
            % Every new game starts with empty status bars
            reset_hud();

            % Show the opening screen
            show_welcome();

            % Ask the visitor for their age range
            level = select_age_range();
            playStarted = datetime('now');          % timestamp 1: age group picked

            % Run the five question stages in order
            for k = 1:numel(STAGES)
                run_stage(STAGES(k), level, k);
            end

            % Final stage about deep-sea mining and conservation
            run_conservation_stage(level);
            playFinished = datetime('now');         % timestamp 2: Continue after the mining fact
            record_play(level, playStarted, playFinished);

            % Return the exhibit to its starting state
            reset_exhibit();

            % Show the closing screen (waits for Play Again)
            show_end();
        end
    end

    % ---------- PLAY LOG ----------
    function record_play(level, started, finished)
        % Add one finished game to the log and rewrite the file
        plays(end+1) = struct('level', level, 'started', started, 'finished', finished);
        secs = seconds(finished - started);
        fprintf('Play %d finished: %s (%s)\n', numel(plays), fmt_duration(secs), AGE_LABELS{level});
        write_play_log(logFile, runStart, plays, AGE_LABELS);
    end

    % ---------- AGE SELECTION ----------
    function level = select_age_range()
        show_screen('HOW OLD ARE YOU?', 'yellow', 'Pick your age group.', ...
                    AGE_LABELS, false, false);
        level = wait_for_selection();           % button index = level 1, 2, or 3
    end

    % ---------- GENERIC QUESTION STAGE ----------
    function run_stage(stage, level, stageNum)
        % Pick the question for this stage at the selected difficulty
        q = get_question(stageNum, level, false);

        % Put the question on the tablet
        show_screen(stage.title, 'yellow', q.text, q.answers, false, false);

        answeredCorrectly = false;
        while ~answeredCorrectly
            answer = wait_for_selection();      % visitor picks an answer
            if q.allCorrect || answer == q.correctIdx
                answeredCorrectly = true;
            else
                % Wrong answer: hint-style message, gray out that button, try again
                ui.disabled = unique([ui.disabled, answer]);
                show_message('Not quite, try again!', 'yellow');
            end
        end
        show_message('Correct, well done!', 'green');

        % Some bars fill before the Pico acts (armor goes on before the crab strikes)
        if strcmp(stage.hudWhen, 'before')
            fill_bar(stage.hudBar);
        end

        % Tell the Pico to run its action for a correct answer
        for i = 1:numel(stage.picoOnCorrect)
            send_to_pico(stage.picoOnCorrect{i});
            wait_for_pico_done();
        end

        % Most bars fill once the Pico has finished
        if strcmp(stage.hudWhen, 'after')
            fill_bar(stage.hudBar);
        end

        % Show the "correct" screen with the fun fact
        if ~isempty(q.funFact)
            show_fact(stage.correctTitle, q.funFact);
        end

        % Tell the Pico to move on to the next position
        for i = 1:numel(stage.picoAfterFact)
            send_to_pico(stage.picoAfterFact{i});
            wait_for_pico_done();
        end
    end

    % ---------- FINAL STAGE: MINING & CONSERVATION ----------
    function run_conservation_stage(level)
        % Every answer choice is correct on this question
        q = get_question(6, level, true);
        show_screen(FINAL_TITLE, 'yellow', q.text, q.answers, false, false);

        wait_for_selection();                   % accept whichever answer is picked

        % Light the mining machine and move it toward the vent
        send_to_pico(MSG_MINING_START);
        wait_for_pico_done();

        % Show the mining and conservation information
        show_fact(FINAL_CORRECT_TITLE, q.funFact);
    end

    % ---------- RESET ----------
    function reset_exhibit()
        send_to_pico(MSG_RESET);
        wait_for_pico_done();
    end

    % ---------- PICO COMMUNICATION ----------
    function send_to_pico(message)
        % Send one command line to the Pico (switches connection if the link dropped)
        check_open();
        lastSent = message;
        stamp = datestr(now, 'HH:MM:SS');                     %#ok<TNOW1,DATST>
        fprintf('[%s] SEND -> %s (%s)\n', stamp, message, picoHow);
        if isempty(pico), return; end
        try
            flush(pico, "input");        % drop old replies so only this command's DONE counts
            writeline(pico, message);
        catch ME
            warning('exhibit:picoLost', 'Lost the Pico on %s (%s). Switching...', picoHow, ME.message);
            switch_and_resend(message);
        end
    end

    function done = switch_and_resend(message)
        % Reconnect (trying the other connection too), let the Pico finish
        % whatever it was doing, then send the command again.
        % Returns true if the Pico turned out to have finished it already.
        reconnect_pico();
        done = wait_until_quiet(message);
        if done
            fprintf('           (the Pico had already finished %s)\n', message);
            return;
        end
        fprintf('[resend] SEND -> %s (%s)\n', message, picoHow);
        try
            flush(pico, "input");
            writeline(pico, message);
        catch ME
            warning('exhibit:picoLost', 'Resend failed (%s). Trying again...', ME.message);
            done = switch_and_resend(message);
        end
    end

    function reconnect_pico()
        % Keep trying the connections in PICO_ORDER until one works
        try, delete(pico); catch, end
        pico = [];
        while true
            check_open();
            try
                [pico, picoHow] = connect_pico(USE_PICO, PICO_ORDER, PICO_USB_PORT, ...
                                               PICO_BAUD, PICO_WIFI_ADDRESS);
                fprintf('Pico: back on %s\n', picoHow);
                return;
            catch ME
                fprintf('Pico: still unreachable (%s). Retrying in %g s...\n', ...
                        strtok(ME.message, newline), PICO_RETRY_S);
                pause(PICO_RETRY_S);
            end
        end
    end

    function done = wait_until_quiet(message)
        % Read the new link until the Pico has said nothing for PICO_QUIET_S.
        % If it reports DONE for this command meanwhile, it already finished it.
        done = false;
        quiet = tic;
        while toc(quiet) < PICO_QUIET_S
            check_open();
            try
                while pico.NumBytesAvailable > 0
                    reply = readline(pico);
                    if isempty(reply), break; end
                    reply = strtrim(string(reply));
                    quiet = tic;                         % still talking: keep waiting
                    if reply == "DONE:" + string(message)
                        done = true;
                        return;
                    end
                end
            catch
                return;                                  % this link failed too; the resend will notice
            end
            pause(0.05);
        end
    end

    function wait_for_pico_done()
        % Wait for the Pico to reply DONE. Shows "Please wait..." meanwhile.
        % Plays a sound for each cue line that arrives on the way.
        % Taps are ignored while waiting. Gives up after PICO_TIMEOUT seconds.
        set_waiting(true);

        if isempty(pico)                        % simulation
            simulate_pico();
            set_waiting(false);
            return;
        end

        gotDone = false;
        t0 = tic;
        heard = tic;                            % time since the Pico last sent anything
        while ~gotDone && toc(t0) < PICO_TIMEOUT
            check_open();                       % stops here if the window was closed
            linkOk = true;
            try
                while pico.NumBytesAvailable > 0
                    reply = readline(pico);
                    if isempty(reply), break; end   % partial line; try again next loop
                    reply = strtrim(string(reply));
                    heard = tic;
                    if startsWith(reply, "DONE")
                        fprintf('           <- %s\n', reply);
                        gotDone = true;
                        break;
                    elseif isfield(SOUND_CUES, char(reply))
                        play_cue(char(reply));      % in sync with the Pico's lights / claw
                        fprintf('           <- %s (sound)\n', reply);
                    elseif strlength(reply) > 0
                        fprintf('           <- (ignored) %s\n', reply);
                    end
                end
            catch ME
                linkOk = false;
                warning('exhibit:picoLost', 'Lost the Pico on %s (%s). Switching...', picoHow, ME.message);
            end
            if linkOk && ~gotDone && toc(heard) > PICO_SILENT_S
                linkOk = false;
                warning('exhibit:picoLost', 'The Pico went silent on %s. Switching...', picoHow);
            end
            if ~linkOk
                gotDone = switch_and_resend(lastSent);  % may find it already finished
                t0 = tic;                               % fresh time budget for the resent command
                heard = tic;
                continue;
            end
            pause(0.02);                        % lets the screen update; short so sounds stay in sync
        end
        check_open();

        if ~gotDone
            warning('exhibit:picoTimeout', ...
                    'No DONE from the Pico after %g seconds. Continuing anyway.', PICO_TIMEOUT);
        end
        set_waiting(false);
    end

    function simulate_pico()
        % No Pico: wait a moment, playing the sound cues the real Pico would send
        if isfield(SIM_CUES, lastSent)
            plan = SIM_CUES.(lastSent);
        else
            plan = struct('cue', {{}}, 't', []);
        end
        total = max([PICO_SIM_DELAY, plan.t + 0.8]);
        nxt = 1;
        t0 = tic;
        while toc(t0) < total
            check_open();
            while nxt <= numel(plan.t) && toc(t0) >= plan.t(nxt)
                play_cue(plan.cue{nxt});
                fprintf('           <- %s (sound, simulated)\n', plan.cue{nxt});
                nxt = nxt + 1;
            end
            pause(0.02);
        end
        check_open();
        fprintf('           <- DONE (simulated)\n');
    end

    function release_pico()
        % Turn the hardware off and hand the port back (safe to call twice)
        if isempty(pico), return; end
        try
            writeline(pico, MSG_RESET);
            fprintf('SEND -> %s (closing)\n', MSG_RESET);
        catch
        end
        try
            delete(pico);
        catch
        end
        pico = [];
    end

    % ---------- SOUND ----------
    function start_ambient()
        % Loop the ocean sound: when it ends, it starts again
        if isempty(snd.ambient), return; end
        ambientOn = true;
        snd.ambient.StopFcn = @(p, ~) ambient_ended(p);
        play(snd.ambient);
    end

    function ambient_ended(p)
        if ambientOn && isvalid(fig)
            play(p);
        end
    end

    function play_cue(cue)
        % Play the sound for one Pico cue, alternating between its two players
        if ~isfield(snd.fx, cue), return; end
        players = snd.fx.(cue);
        k = snd.next.(cue);
        try
            play(players{k});
        catch
        end
        snd.next.(cue) = 3 - k;                 % 1 -> 2 -> 1 ...
    end

    function play_tick(icon)
        % Blip for one status-bar icon filling (icon 1..10, each a little higher)
        if icon > numel(snd.tick) || isempty(snd.tick{icon}), return; end
        try
            play(snd.tick{icon});
        catch
        end
    end

    function stop_sounds()
        % Silence everything (safe to call twice)
        ambientOn = false;
        try
            if ~isempty(snd.ambient), stop(snd.ambient); end
            for t = 1:numel(snd.tick)
                if ~isempty(snd.tick{t}), stop(snd.tick{t}); end
            end
            cues = fieldnames(snd.fx);
            for c = 1:numel(cues)
                players = snd.fx.(cues{c});
                for p = 1:numel(players), stop(players{p}); end
            end
        catch
        end
    end

    % ---------- SCREENS ----------
    function show_welcome()
        show_screen('SURVIVE THE VENT', 'yellow', ...
                    'Help the scaly foot snail reach its home!', ...
                    {'START'}, false, true);
        wait_for_selection();
    end

    function show_fact(title, body)
        % Green "correct" screen with a Continue button
        show_screen(title, 'green', body, {'CONTINUE'}, true, true);
        wait_for_selection();
    end

    function show_end()
        % I don't like how this sounds, we need to make it say anything
        % else really
        show_screen('YOU CAN HELP!', 'yellow', ...
                    'Protect the snails by learning about their adaptations and sharing what you know.', ...
                    {'PLAY AGAIN'}, false, true);
        wait_for_selection();
    end

    % ---------- SCREEN STATE ----------
    function show_screen(title, titleColor, body, buttons, isFact, wide)
        % Replace everything on screen with a new screen
        check_open();
        ui.title         = char(title);
        ui.titleColor    = titleColor;
        ui.body          = char(body);
        ui.buttons       = cellfun(@char, buttons, 'UniformOutput', false);
        ui.wide          = wide;
        ui.isFact        = isFact;
        ui.disabled      = [];
        ui.message       = '';
        ui.waiting       = false;
        ui.hasScreen     = true;
        draw_screen();
        shownTic = tic;
    end

    function show_message(txt, color)
        % Line of text above the answer buttons
        ui.message      = txt;
        ui.messageColor = color;
        update_details();
    end

    function set_waiting(tf)
        ui.waiting = tf;
        update_details();
    end

    % ---------- DRAWING ----------
    function redraw_all()
        % Rebuild the background (and the current screen) for the window size
        if ~isvalid(fig), return; end
        if busy, needRedraw = true; return; end
        g = geometry();
        if isempty(bgImage) || ~isvalid(bgImage) || ~isequal(bgSize, [g.W g.H])
            delete(screenObjs(isvalid(screenObjs)));
            screenObjs = gobjects(0);
            if ~isempty(bgImage) && isvalid(bgImage), delete(bgImage); end
            bgPixels = cover_nearest(BG_IMG, g.H, g.W);

            bgImage  = uiimage(fig, 'ImageSource', bgPixels, ...
                               'Position', [1 1 g.W g.H], 'ScaleMethod', 'stretch');
            bgSize = [g.W g.H];
            draw_hud();
            draw_screen();
        end
    end

    function draw_screen()
        % Delete the old screen and draw the one described by ui
        check_open();
        busy = true;
        delete(screenObjs(isvalid(screenObjs)));
        screenObjs = gobjects(0);
        btnArt = gobjects(0);  btnText = gobjects(0);  btnShade = gobjects(0);
        btnImgs = {};  btnIsOff = false(0);
        msgLbl = gobjects(0);  waitLbl = gobjects(0);

        if ui.hasScreen
            g = geometry();

            % Title
            [c, sh] = colors_for(ui.titleColor);
            [lines, sz] = fit_text(ui.title, 1440, 160, 110, 40, true);
            add_text([80 50 1440 160], lines, sz, true, c, sh, 8, 'center', g);

            % Question / fact text
            if ui.isFact
                r = [140 250 1320 280];  maxSz = 50;  vAlign = 'top';   % above the Continue button
            else
                r = [140 235 1320 215];  maxSz = 46;  vAlign = 'center';
            end
            [lines, sz] = fit_text(ui.body, r(3), r(4), maxSz, 18, false);
            add_text(r, lines, sz, false, CLR.white, CLR.textShadow, 4, vAlign, g);

            % Hint / correct message line (filled in by update_details)
            msgLbl = add_text([80 455 1440 48], {''}, 34, true, ...
                              CLR.yellow, CLR.yellowShadow, 3, 'center', g);

            % Buttons: picture + text + invisible click target on top
            n = numel(ui.buttons);
            rects = button_rects(n, ui.wide);
            k = max(1, round(BTN_PIXEL * g.s));
            btnImgs = cell(n, 2);
            for b = 1:n
                R   = px_rect(g, rects{b});
                pos = to_pos(g, R);
                [art, a] = nine_slice(BTN_RGB, BTN_ALPHA, R(3), R(4), k, BTN_SLICE);
                under = bg_region(R);
                btnImgs{b, 1} = blend(under, art, a, 1.0);   % normal
                btnImgs{b, 2} = blend(under, art, a, 0.5);   % grayed out
                btnArt(b) = uiimage(fig, 'ImageSource', btnImgs{b, 1}, ...
                                    'Position', pos, 'ScaleMethod', 'stretch');
                screenObjs(end+1) = btnArt(b); %#ok<AGROW>

                inner = rects{b} + [38 32 -76 -64];          % inside the button border
                if ui.wide, maxB = 64; else, maxB = 50; end
                [lines, sz] = fit_text(ui.buttons{b}, inner(3), inner(4), maxB, 16, false);
                pair = add_text(inner, lines, sz, true, CLR.white, CLR.btnShadow, 4, 'center', g);
                btnShade(b) = pair(1);
                btnText(b)  = pair(2);

                hit = uiimage(fig, 'ImageSource', HIT_PNG, 'Position', pos, ...
                              'ScaleMethod', 'stretch', ...
                              'ImageClickedFcn', @(~,~) on_tap(b));
                screenObjs(end+1) = hit; %#ok<AGROW>
            end
            btnIsOff = false(1, n);

            % "Please wait" line (shown by update_details)
            waitLbl = add_text([0 942 1600 40], {'Please wait...'}, 26, false, ...
                               CLR.white, CLR.textShadow, 3, 'center', g);
            set(waitLbl, 'Visible', 'off');

        end

        busy = false;
        update_details();
        if needRedraw
            needRedraw = false;
            redraw_all();
        end
    end

    function update_details()
        % Update message, grayed-out buttons and waiting text in place
        if ~isvalid(fig) || ~ui.hasScreen || busy, return; end

        if numel(msgLbl) == 2 && all(isvalid(msgLbl))
            [c, sh] = colors_for(ui.messageColor);
            set(msgLbl, 'Text', ui.message);
            msgLbl(1).FontColor = sh;
            msgLbl(2).FontColor = c;
        end

        for b = 1:numel(btnArt)
            off = ismember(b, ui.disabled);
            if off ~= btnIsOff(b) && isvalid(btnArt(b))
                btnArt(b).ImageSource = btnImgs{b, 1 + off};
                if off
                    btnText(b).FontColor = CLR.btnOffText;
                    btnShade(b).Visible  = 'off';
                else
                    btnText(b).FontColor = CLR.white;
                    btnShade(b).Visible  = 'on';
                end
                btnIsOff(b) = off;
            end
        end

        if numel(waitLbl) == 2 && all(isvalid(waitLbl))
            set(waitLbl, 'Visible', onoff(ui.waiting));
        end
        drawnow;
    end

    function pair = add_text(rectD, lines, sz, bold, color, shadowColor, offset, vAlign, g)
        % Centered text that belongs to the current screen
        pair = make_text_pair(rectD, lines, sz, bold, color, shadowColor, offset, vAlign, g, 'center');
        screenObjs = [screenObjs, pair];
    end

    function pair = make_text_pair(rectD, lines, sz, bold, color, shadowColor, offset, vAlign, g, hAlign)
        % A label plus a dark copy behind it (fake text shadow)
        R   = px_rect(g, rectD);
        pos = to_pos(g, R);
        d   = max(1, round(offset * g.s));
        if bold, fw = 'bold'; else, fw = 'normal'; end
        common = {'Text', lines(:), 'FontName', FONT, 'FontSize', max(1, sz * g.s), ...
                  'FontWeight', fw, 'HorizontalAlignment', hAlign, ...
                  'VerticalAlignment', vAlign};
        shade = uilabel(fig, common{:}, 'FontColor', shadowColor, ...
                        'Position', pos + [d -d 0 0]);
        front = uilabel(fig, common{:}, 'FontColor', color, 'Position', pos);
        pair = [shade front];
    end

    % ---------- STATUS BARS (HUD) ----------
    function draw_hud()
        % Build the labels and icon strips (only when the window size changes)
        delete(hudObjs(isvalid(hudObjs)));
        hudObjs = gobjects(0);
        hudImg  = gobjects(1, numel(HUD_LAYOUT));
        hudRect = zeros(numel(HUD_LAYOUT), 4);
        g = geometry();
        hudK = max(1, round(HUD_ART_PX * g.s));
        for j = 1:numel(HUD_LAYOUT)
            L   = HUD_LAYOUT(j);
            top = HUD_ROW_TOP(L.row);

            % Label (a little taller than the row so the font isn't squeezed)
            box = [L.labelX, top - 6, L.labelW, HUD_ROW_H + 12];
            [lines, sz] = fit_text(L.label, box(3), box(4), 46, 20, true);
            pair = make_text_pair(box, lines, sz, true, CLR.white, CLR.hudShadow, ...
                                  4, 'center', g, L.align);
            hudObjs = [hudObjs, pair]; %#ok<AGROW>

            % Icon strip, vertically centered in its row
            [artH, artW, ~] = size(HUD_ART.(L.name).full.rgb);
            w  = artW * hudK;  h = artH * hudK;
            x0 = round(g.ox + L.stripX * g.s);
            y0 = round(g.oy + (top + HUD_ROW_H / 2) * g.s - h / 2);
            hudRect(j, :) = [x0, y0, w, h];
            img = hud_strip_image(j);
            pos = to_pos(g, hudRect(j, :));
            hudImg(j) = uiimage(fig, 'ImageSource', img, 'Position', pos, ...
                                'ScaleMethod', 'stretch');
            hudObjs(end+1) = hudImg(j); %#ok<AGROW>
        end
    end

    function img = hud_strip_image(j)
        % Picture of bar j with hud.(name) icons full, over the background
        L   = HUD_LAYOUT(j);
        art = HUD_ART.(L.name);
        [rgb, a] = build_strip(art.full, art.empty, HUD_SLOTS, hud.(L.name), L.fromRight);
        rows = ceil((1:size(rgb, 1) * hudK) / hudK);     % blow up each art pixel
        cols = ceil((1:size(rgb, 2) * hudK) / hudK);
        rgb  = rgb(rows, cols, :);
        a    = a(rows, cols);
        img  = blend(bg_region(hudRect(j, :)), rgb, a, 1.0);
    end

    function update_bar(name)
        % Redraw one bar after its value changed
        j = find(strcmp({HUD_LAYOUT.name}, name), 1);
        if ~isempty(j) && numel(hudImg) >= j && isvalid(hudImg(j))
            hudImg(j).ImageSource = hud_strip_image(j);
        end
    end

    function fill_bar(name)
        % Fill a bar from its current value to full, one icon at a time
        if isempty(name), return; end
        for v = (hud.(name) + 1):HUD_SLOTS
            check_open();
            hud.(name) = v;
            update_bar(name);
            drawnow;                            % icon appears...
            play_tick(v);                       % ...with its blip
            pause(HUD_FILL_PAUSE);
        end
    end

    function reset_hud()
        % Empty every bar
        names = fieldnames(hud);
        for j = 1:numel(names)
            hud.(names{j}) = 0;
            update_bar(names{j});
        end
        drawnow;
    end

    function [c, sh] = colors_for(name)
        if strcmp(name, 'green')
            c = CLR.green;   sh = CLR.greenShadow;
        else
            c = CLR.yellow;  sh = CLR.yellowShadow;
        end
    end

    function g = geometry()
        % Scale and offset that fit the 1600x1000 design canvas in the window
        p = fig.InnerPosition;
        W = max(1, round(p(3)));  H = max(1, round(p(4)));
        s = min(W / STAGE_W, H / STAGE_H);
        g = struct('W', W, 'H', H, 's', s, ...
                   'ox', (W - STAGE_W * s) / 2, 'oy', (H - STAGE_H * s) / 2);
    end

    function R = px_rect(g, r)
        % Design rect [x top w h] -> window pixels [x0 y0 w h], measured from top-left
        R = [round(g.ox + r(1) * g.s), round(g.oy + r(2) * g.s), ...
             max(1, round(r(3) * g.s)), max(1, round(r(4) * g.s))];
    end

    function pos = to_pos(g, R)
        % Top-left pixel rect -> MATLAB Position (measured from bottom-left)
        pos = [R(1) + 1, g.H - R(2) - R(4) + 1, R(3), R(4)];
    end

    function out = bg_region(R)
        % The background pixels that sit behind a rectangle
        rows = min(max((R(2) + 1):(R(2) + R(4)), 1), size(bgPixels, 1));
        cols = min(max((R(1) + 1):(R(1) + R(3)), 1), size(bgPixels, 2));
        out = bgPixels(rows, cols, :);
    end

    % ---------- INPUT / WINDOW HELPERS ----------
    function on_tap(idx)
        % idx = button number
        if ui.waiting || toc(shownTic) < TAP_GUARD, return; end
        if idx > 0 && ismember(idx, ui.disabled), return; end
        set_selection(idx);
    end

    function set_selection(val)
        selection = val;
        uiresume(fig);
    end

    function val = wait_for_selection()
        selection = [];
        uiwait(fig);                            % blocks until a tap or close
        check_open();
        val = selection;
    end

    function check_open()
        if ~isvalid(fig)
            error('exhibit:closed', 'Exhibit window was closed.');
        end
    end

    function close_app()
        stop_sounds();                          % silence
        release_pico();                         % hardware off, port freed
        delete(fig);                            % also releases uiwait
    end
end

% ---------- LOCAL (NON-NESTED) FUNCTIONS ----------
function write_play_log(file, runStart, plays, ageLabels)
% Write the whole play log for this run as a text file. A problem writing it
% only gives a warning, so the game keeps going.
try
    folder = fileparts(file);
    if ~isfolder(folder), mkdir(folder); end
    fid = fopen(file, 'w');
    if fid < 0, error('exhibit:log', 'cannot open %s for writing', file); end
    closer = onCleanup(@() fclose(fid));
    stamp = 'yyyy-MM-dd HH:mm:ss';

    fprintf(fid, 'SURVIVE THE VENT - PLAY LOG\n');
    fprintf(fid, 'Run started:   %s\n', char(runStart, stamp));
    fprintf(fid, 'Last updated:  %s\n\n', char(datetime('now'), stamp));
    fprintf(fid, 'A play starts when the age group is picked and ends when Continue is\n');
    fprintf(fid, 'pressed after the mining screen. Games left unfinished are not counted.\n\n');

    fprintf(fid, '%-6s %-10s %-21s %-21s %s\n', 'Play', 'Age', 'Started', 'Finished', 'Time played');
    fprintf(fid, '%s\n', repmat('-', 1, 76));
    secs = zeros(1, numel(plays));
    for i = 1:numel(plays)
        secs(i) = seconds(plays(i).finished - plays(i).started);
        fprintf(fid, '%-6d %-10s %-21s %-21s %s\n', i, ageLabels{plays(i).level}, ...
                char(plays(i).started, stamp), char(plays(i).finished, stamp), fmt_duration(secs(i)));
    end
    if isempty(plays)
        fprintf(fid, '(no finished plays yet)\n');
    end
    fprintf(fid, '%s\n\n', repmat('-', 1, 76));

    fprintf(fid, 'Number of plays:       %d\n', numel(plays));
    fprintf(fid, 'Total time played:     %s\n', fmt_duration(sum(secs)));
    if isempty(plays)
        fprintf(fid, 'Average time engaged:  -\n');
    else
        fprintf(fid, 'Average time engaged:  %s\n', fmt_duration(mean(secs)));
        fprintf(fid, 'Shortest / longest:    %s / %s\n', fmt_duration(min(secs)), fmt_duration(max(secs)));
    end
    for lv = 1:numel(ageLabels)                       % plays per age group
        n = sum([plays.level] == lv);
        fprintf(fid, 'Plays, ages %-9s  %d\n', [ageLabels{lv} ':'], n);
    end
catch ME
    warning('exhibit:log', 'Could not write the play log (%s)', ME.message);
end
end

function txt = fmt_duration(secs)
% 95.4 -> '1 min 35 s'
secs = round(secs);
txt = sprintf('%d min %02d s', floor(secs / 60), mod(secs, 60));
end

function snd = load_sounds(enabled, soundDir, ambientFile, ambientVol, fxVol, cues, ...
                           tickFile, tickVol, tickSteps)
% Load the ocean loop, two players per cue sound, and one tick player per
% status-bar icon. A missing or broken file just leaves that sound out (with
% a warning); the game still runs.
snd = struct('ambient', [], 'fx', struct(), 'next', struct(), 'tick', {{}});
if ~enabled
    fprintf('Sound: off (SOUND_ON = false)\n');
    return;
end
snd.ambient = make_player(fullfile(soundDir, ambientFile), ambientVol);
names = fieldnames(cues);
for j = 1:numel(names)
    file = fullfile(soundDir, cues.(names{j}));
    p1 = make_player(file, fxVol);
    if isempty(p1), continue; end
    snd.fx.(names{j})   = {p1, make_player(file, fxVol)};
    snd.next.(names{j}) = 1;
end
snd.tick = make_tick_players(fullfile(soundDir, tickFile), tickVol, tickSteps);
end

function players = make_tick_players(file, vol, steps)
% One player per icon, each pitched up by steps(i) semitones (resampled, so
% every player still uses the file's own sample rate)
players = {};
try
    [y, fs] = audioread(file);
    y = mean(y, 2) * vol;                             % mono
    n = size(y, 1);
    players = cell(1, numel(steps));
    for i = 1:numel(steps)
        ratio = 2 ^ (steps(i) / 12);                  % >1 = higher and shorter
        yi = interp1(1:n, y, 1:ratio:n, 'linear')';
        players{i} = audioplayer(min(1, max(-1, yi)), fs);
    end
catch ME
    warning('exhibit:sound', 'Could not load sound %s (%s)', file, ME.message);
    players = {};
end
end

function p = make_player(file, vol)
% audioplayer for one sound file at a volume from 0 to 1, or [] if it fails
p = [];
try
    [y, fs] = audioread(file);
    p = audioplayer(min(1, max(-1, y * vol)), fs);
catch ME
    warning('exhibit:sound', 'Could not load sound %s (%s)', file, ME.message);
end
end

function [pico, how] = connect_pico(usePico, order, usbPort, baud, wifiAddr)
% Open a link to the Pico W, trying each connection in order ("wifi", "usb")
% until one works. Errors if none does. Returns [] to simulate it.
pico = [];
how  = "simulated";
if ~usePico
    fprintf('Pico: SIMULATED (USE_PICO = false)\n');
    return;
end
problems = strings(0);
for kind = string(order)
    try
        if kind == "wifi"
            addr = string(wifiAddr);
            if startsWith(addr, "tcp:"), addr = extractAfter(addr, 4); end
            pico = open_wifi(addr);
        elseif kind == "usb"
            port = string(usbPort);
            if strlength(port) == 0, port = find_usb_pico(); end
            if strlength(port) == 0
                error('exhibit:noUsb', 'no Pico found on a USB cable');
            end
            pico = open_usb(port, baud);
        else
            error('exhibit:badOrder', 'PICO_ORDER entries must be "wifi" or "usb"');
        end
        configureTerminator(pico, "LF");
        flush(pico);
        how = kind;
        return;
    catch ME
        problems(end+1) = kind + ": " + string(ME.message); %#ok<AGROW>
        fprintf('Pico: %s did not work (%s)\n', kind, strtok(ME.message, newline));
        pico = [];
    end
end
error('exhibit:noPico', ['Could not reach the Pico.\n  %s\n' ...
      'WiFi: join the SurviveTheVent network (password miamivice) on this tablet.\n' ...
      'Cable: plug the Pico in by USB and close Thonny (it holds the port).\n' ...
      'Set USE_PICO = false to simulate.'], strjoin(problems, newline + "  "));
end

function port = find_usb_pico()
% The Pico's USB serial port, or "" if none is plugged in
port = "";
ports = serialportlist("available");
if isempty(ports), return; end
cand = ports(contains(ports, "cu.usbmodem"));                         % Mac
if isempty(cand), cand = ports(contains(ports, ["usbmodem" "ttyACM"])); end   % Linux
if isempty(cand) && ispc && isscalar(ports), cand = ports; end        % Windows: the only COM port
if ~isempty(cand), port = cand(end); end
end

function p = open_usb(portName, baud)
try
    p = serialport(portName, baud, "Timeout", 1);
catch ME
    error('exhibit:noPico', 'could not open %s (%s). Is Thonny still connected to the Pico?', ...
          portName, ME.message);
end
fprintf('Pico: connected over USB on %s\n', portName);
end

function p = open_wifi(hostPort)
% hostPort is "IP:port" or just "IP" (port 7777)
hp = split(string(hostPort), ":");
host = hp(1);
port = 7777;
if numel(hp) >= 2, port = str2double(hp(2)); end
try
    p = tcpclient(host, port, "Timeout", 1, "ConnectTimeout", 3);
catch ME
    error('exhibit:noPico', 'could not reach %s:%d (%s)', host, port, ME.message);
end
fprintf('Pico: connected over WiFi to %s:%d\n', host, port);
end

function s = make_stage(title, onCorrect, correctTitle, afterFact, hudBar, hudWhen)
    % Bundle one stage's settings into a struct (empty cell = "none")
    s = struct('title', title, ...
               'picoOnCorrect', {onCorrect}, ...
               'correctTitle', correctTitle, ...
               'picoAfterFact', {afterFact}, ...
               'hudBar', hudBar, ...
               'hudWhen', hudWhen);
end

function art = load_hud_art(assetDir, names, srcPixel)
    % Load <name>_full.png and <name>_empty.png for each bar, shrunk so
    % that one array element = one art pixel
    art = struct();
    for j = 1:numel(names)
        art.(names{j}).full  = load_icon_strip(fullfile(assetDir, [names{j} '_full.png']),  srcPixel);
        art.(names{j}).empty = load_icon_strip(fullfile(assetDir, [names{j} '_empty.png']), srcPixel);
    end
end

function strip = load_icon_strip(file, srcPixel)
    [rgb, ~, a] = imread(file);
    if isempty(a), a = 255 * ones(size(rgb, 1), size(rgb, 2), 'uint8'); end
    mid = ceil(srcPixel / 2);                         % sample the middle of each block
    strip.rgb = rgb(mid:srcPixel:end, mid:srcPixel:end, :);
    strip.a   = a(mid:srcPixel:end, mid:srcPixel:end);
end

function [rgb, a] = build_strip(full, empty, slots, filled, fromRight)
    % Combine full and empty icons into one bar. Neighboring icons share
    % their 1-pixel outline, so a strip is slots * pitch + 1 pixels wide.
    [h, w, ~] = size(full.rgb);
    pitch = (w - 1) / slots;
    cellW = pitch + 1;
    rgb = zeros(h, w, 3, 'uint8');
    a   = zeros(h, w, 'uint8');
    for i = 1:slots
        if fromRight
            isFull = i > slots - filled;
        else
            isFull = i <= filled;
        end
        if isFull, src = full; else, src = empty; end
        cols = (i - 1) * pitch + (1:cellW);
        srcA = src.a(:, cols);
        srcC = src.rgb(:, cols, :);
        m    = srcA > 0;                              % only copy the icon's pixels
        blkA = a(:, cols);      blkA(m) = srcA(m);
        blkC = rgb(:, cols, :);
        m3   = repmat(m, 1, 1, 3);
        blkC(m3) = srcC(m3);
        a(:, cols) = blkA;
        rgb(:, cols, :) = blkC;
    end
end

function q = get_question(stageNum, level, allCorrect)
    bank = question_bank();
    q = bank{stageNum, level};
    q.allCorrect = allCorrect;
end

function rects = button_rects(n, wide)
    % Button rectangles on the design canvas, [x top w h]
    % Answer buttons are sized for three across, like the mockups
    % (440 wide, 60 apart). The row is centered if there are fewer.
    if wide
        rects = {[470 550 660 160]};
        return;
    end
    BTN_W = 440;  BTN_H = 236;  GAP = 60;  TOP = 512;
    rowW  = n * BTN_W + max(n - 1, 0) * GAP;
    left  = (1600 - rowW) / 2;
    rects = cell(1, n);
    for i = 1:n
        rects{i} = [left + (i - 1) * (BTN_W + GAP), TOP, BTN_W, BTN_H];
    end
end

function [lines, sz] = fit_text(txt, boxW, boxH, maxSz, minSz, singleLine)
    % Largest font size (design px) at which txt fits the box.
    % Monocraft is monospace, so every character has the same width.
    CHAR_W = 0.667;      % character width / font size (from the font file)
    LINE_H = 1.47;       % line height / font size (from the font file)
    txt = char(txt);
    for sz = maxSz:-2:minSz
        perLine = floor(0.95 * boxW / (CHAR_W * sz));
        if singleLine
            lines = {txt};
            ok = numel(txt) <= perLine && LINE_H * sz <= boxH;
        else
            [lines, longest] = wrap_words(txt, perLine);
            ok = longest <= perLine && numel(lines) * LINE_H * sz <= boxH;
        end
        if ok, return; end
    end
end

function [lines, longest] = wrap_words(txt, perLine)
    % Split text into lines of at most perLine characters, at spaces
    words = strsplit(strtrim(txt));
    lines = {};  cur = '';  longest = 0;
    for w = 1:numel(words)
        word = words{w};
        longest = max(longest, numel(word));
        if isempty(cur)
            cur = word;
        elseif numel(cur) + 1 + numel(word) <= perLine
            cur = [cur ' ' word]; %#ok<AGROW>
        else
            lines{end+1, 1} = cur; %#ok<AGROW>
            cur = word;
        end
    end
    if ~isempty(cur) || isempty(lines)
        lines{end+1, 1} = cur;
    end
end

function [rgb, a] = nine_slice(src, alpha, w, h, k, slice)
    % Resize a pixel-art frame without stretching its corners (nearest pixel)
    if isempty(alpha), alpha = 255 * ones(size(src, 1), size(src, 2), 'uint8'); end
    cols = slice_map(w, size(src, 2), k, slice);
    rows = slice_map(h, size(src, 1), k, slice);
    rgb = src(rows, cols, :);
    a   = alpha(rows, cols);
end

function idx = slice_map(n, srcN, k, slice)
    b = min(slice * k, floor(n / 2));
    p = 1:n;
    idx = zeros(1, n);
    first = p <= b;
    last  = p > n - b;
    mid   = ~first & ~last;
    idx(first) = ceil(p(first) / k);
    idx(last)  = srcN - ceil((n - p(last) + 1) / k) + 1;
    midSrc = (slice + 1):(srcN - slice);
    nm = nnz(mid);
    if nm > 0
        t = ((1:nm) - 0.5) / nm;
        idx(mid) = midSrc(1) + floor(t * numel(midSrc));
    end
    idx = min(max(idx, 1), srcN);
end

function out = blend(under, art, alpha, gain)
    % Put art (with transparency) over the background; gain < 1 darkens it
    a = double(alpha) / 255;
    out = uint8(double(under) .* (1 - a) + double(art) * gain .* a);
end

function out = cover_nearest(img, H, W)
    % Scale an image to cover W x H, cropping the edges, keeping hard pixels
    [h, w, ~] = size(img);
    sc = max(W / w, H / h);
    x0 = (w - W / sc) / 2;
    y0 = (h - H / sc) / 2;
    cols = min(w, max(1, floor(x0 + ((1:W) - 0.5) / sc) + 1));
    rows = min(h, max(1, floor(y0 + ((1:H) - 0.5) / sc) + 1));
    out = img(rows, cols, :);
end

function s = onoff(tf)
    if tf, s = 'on'; else, s = 'off'; end
end

function bank = question_bank()
    bank = cell(6, 3);   % {stage, level}

    % Stage 1: how snails move
    bank{1,1} = make_q('The Scaly-Foot Snail is far from home. How can it move back?', ...
                       {'Using its foot', 'Using its head', 'Using its shell'}, ...
                       1, 'The Scaly-Foot Snail is a gastropod, which means "stomach-foot." It glides along the seafloor on its big foot!');
    bank{1,2} = make_q('The Scaly-Foot Snail lives near deep-sea vents, but it is very far from home right now. Which part of its body helps it move across the seafloor?', ...
                       {'Its foot', 'Its head', 'Its shell'}, ...
                       1, 'Scaly-Foot Snails are gastropods, which means "stomach-foot." The snail moves by rippling the muscles in its foot like tiny waves, and its slimy mucus helps it glide along the seafloor.');
    bank{1,3} = make_q('The Scaly-Foot Snail lives near hydrothermal vents, but it has drifted far from home. Snails are gastropods, which means "stomach-foot." Which body part do gastropods use to move?', ...
                       {'Its foot', 'Its head', 'Its shell'}, ...
                       1, 'Scaly-Foot Snails move using waves of muscle along the foot, helped by a layer of mucus. The foot of the snail is also covered in hundreds of tiny, interlocking scales, which is how it got its name.');

    % Stage 2: how snails eat / symbiosis
    bank{2,1} = make_q('The Scaly-Foot Snail is feeling hungry! What should it eat?', {'Fish','Bacteria','Krill'}, 2, "Yum! In fact, tiny bacteria live inside the snail's body and make food for it!");
    bank{2,2} = make_q('The Scaly-Foot Snail is getting hungry. There is no sunlight near the vents, so what can it eat to stay energized?', {'Krill','Bacteria','Fish'}, 2, "There's no sunlight near the vents, so plants can't grow. Instead, bacteria living inside a special part of the snail's body make food from chemicals in the vent water. ");
    bank{2,3} = make_q("Plants can't grow in the dark, so most creatures that live near deep-sea vents rely on tiny organisms that make food from chemicals instead of sunlight. What does the Scaly-Foot Snail depend on to stay energized?", {'Fish','Krill','Bacteria'}, 3, 'The bacteria use a process called chemosynthesis, which means they make energy from deep-sea chemicals instead of sunlight. In turn, the snail houses the bacteria in a special gland in its body. This is called symbiosis: the snail gives the bacteria a home, and the bacteria give the snail food. ');

    % Stage 3: low-oxygen conditions
    bank{3,1} = make_q("The Scaly-Foot Snail's home has very little air, but it needs to breathe. What size heart would help the snail the most?", {'Teeny tiny','Super big','Medium'}, 2, 'The Scaly-Foot Snail needs a very large heart to live so far under the sea! It has the largest heart for its body size of any known animal!');
    bank{3,2} = make_q("Our hearts pump oxygen through our bodies, but the Scaly-Foot Snail lives where there is very little oxygen. How big should the snail's heart be to move the most amount of oxygen through its blood?", {'Teeny tiny','Medium sized','As large as possible'}, 3, "Compared to its body, the Scaly-Foot Snail has the largest heart of any known animal. A big heart helps move scarce oxygen around the snail's whole body.");
    bank{3,3} = make_q("Oxygen is very scarce in the Scaly-Foot Snail's habitat, but the snail still needs it to live. Thus, the Scaly-Foot Snail has the largest heart relative to body size of any known animal. Why would a huge heart help it survive?", {'It pumps more blood, so more oxygen reaches the body','It makes the snail heavier so it can stay on the seafloor','It helps the snail make heat for warmth'}, 1, "Vents have very little oxygen, but the snail's bacteria need it to make food. Scientists think the huge heart helps deliver oxygen to the snail's body and to the gland where the bacteria live.");

    % Stage 4: protection from predators
    % Finish the questions and fun facts challenge...
    bank{4,1} = make_q('Oh no! A crab is attacking! What kind of armor should the snail use to protect itself?', {'Seaweed armor','Coral armor','Iron armor'}, 3, "The Scaly-Foot Snail makes its own shell out of iron! It is so strong that crabs can't crush it.");
    bank{4,2} = make_q('Oh no! A deep-sea crab is attacking! What kind of armor should the snail use to protect itself?', {'Seaweed armor','Iron armor','Coal armor'}, 2, 'The snail makes its shell and scales from iron sulfide, which forms when iron in the water mixes with sulfur from the vents. This strong iron armor protects it from predators like the crab! ');
    bank{4,3} = make_q("Oh no! A deep-sea crab is attacking! This is one of the snail's main predators. What kind of armor should the snail use, and why?", {'Iron armor','Coal armor','Seaweed armor'}, 1, "The snail's shell actually has three layers: an outer layer of iron sulfide, a middle layer for shock absorption, and an inner layer of calcium carbonate. Scientists study these layers to design better armor for people in a process called biomimicry.");

    % Stage 5: snail habitat
    bank{5,1} = make_q('Almost home! The snail wants a place that is not too hot and not too cold. Where should it live?', {'Near the bottom of the vent, where it is warm','At the top of the vent, where it is very hot','Far from the vent, where it is icy'}, 1, 'Home sweet home! Water from a vent can be very hot, but the water around it can be icy cold. The snail likes to live in the middle! ');
    bank{5,2} = make_q("You've almost helped the snail get home! It wants a home that is not too hot and not too cold. Where should it live?", {'Far from the vent in the icy, deep water','At the base of the vent, where it is mildly warm','At the top of the vent, where very hot water keeps flowing'}, 2, "Home sweet home! Water coming out of a vent can be hotter than 750°F (400°C), but the deep sea around it is nearly freezing. The snail lives in the middle, where the water is just right. ");
    bank{5,3} = make_q("You're almost there! Vent water can be extremely hot near the opening and near freezing far from it. The snail needs a stable, mild temperature. Where would it find the best conditions?", {'Far from the vent, in the icy, deep water','At the base of the vent, where heated water mixes with cold seawater','At the top of the vent, where very hot water flows constantly'}, 2, "Home sweet home! The water coming out of an underwater vent can reach up to 750°F (400°C), but it doesn't boil into steam because the pressure miles underwater is hundreds of times what we would feel at the surface. That's why it's important for the snail to stay somewhere warm, but not too hot!");

    % Final stage (6): mining & conservation (every answer is correct)
    bank{6,1} = make_q('Oh no! Humans are digging in the deep sea. This is called mining. Mining can hurt the snail. Which of these is a problem for the snail?', {"It takes away the snail's iron",'It makes dust that covers the snail','It adds bright light to a dark home'}, 1, 'All of these are real problems! Mining can hurt the snail in many ways.');
    bank{6,2} = make_q("Eek! Humans called deep-sea miners are digging in the snail's home. Why is mining dangerous to the snail?", {'It removes the iron from the water','It stirs up dust that covers the snail','It adds too much light to a dark habitat'}, 1, 'All of these are real problems! Mining can harm the snail in several ways at once.');
    bank{6,3} = make_q('Whoa! A mining drill! Deep-sea mining takes minerals from the ocean floor, and it changes the habitat in several ways. Which of these could harm the snail?', {'It removes iron and minerals the snail uses to build its armor','It stirs up sediment that can smother the snail and block the nutrients it needs','It adds bright artificial light to a naturally dark habitat'}, 1, 'All of these are real problems! Scientists worry that these harms could add up, especially for animals like the snail that live in only a few places on Earth.');
end

function q = make_q(text, answers, correctIdx, funFact)
    q = struct('text', text, 'answers', {answers}, ...
               'correctIdx', correctIdx, 'funFact', funFact, ...
               'allCorrect', false);
end