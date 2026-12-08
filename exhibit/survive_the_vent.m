function out = survive_the_vent(varargin)
% SURVIVE_THE_VENT  The Survive the Vent exhibit program: the game, and a dev mode with the belt bench
% dashboard, in one file. Team Miami Vice, GE 1501 Project 2.
%
%   survive_the_vent                    play the game. It finds the Pico by itself: USB if one is plugged
%                                       in, otherwise WiFi at 192.168.4.1 (join the Pico's own network
%                                       SurviveTheVent, password miamivice, first). If the Pico isn't there
%                                       yet it says so and keeps looking.
%   survive_the_vent("Fullscreen", true)   the same, full screen. Other options: "Port" ("COM5",
%                                       "/dev/cu.usbmodem101" or "tcp:IP:7777"), "UsePico" (false = no
%                                       hardware, the Pico is simulated), "AutoPlay" (1 to 3: plays one
%                                       game by itself at that age level).
%   survive_the_vent("dev")             dev mode by itself: the belt bench dashboard (jog the belts, set the
%                                       stops, claw, drill, arcade buttons, timing, upload to the Pico).
%                                       Takes belt_bench's options, e.g. survive_the_vent("dev", "Port", p).
%   survive_the_vent("build")           makes the tablet's browser version of the game (index.html.gz).
% Sounds: the Pico prints LUB, DUB, HIT and VENT as the heart flashes, the claw lands and the vent lights,
% and the game plays the matching sound from assets/sounds/ (lub, dub, clang, vent; tick as each
% status-bar icon fills, ocean in the background). A missing file gets a built-in sound. The tablet page uses the small mp3 copies
% in tablet/sounds/. Every finished play is sent to the Pico's play
% log (http://192.168.4.1/log, /plays.csv).
%
%   survive_the_vent("test")            plays one game by itself with a simulated Pico (checks the program).
%
% Dev mode from inside the game: on the welcome screen tap the top left corner 5 times (or press Ctrl+D).
% The game hands the Pico to the dashboard; closing the dashboard brings the game back.
%
% On a tablet that can't run MATLAB (Android, iPad): the Pico serves the same game as a web page. Join
% SurviveTheVent on the tablet and open http://192.168.4.1 in its browser. That page is built from this
% file's questions and pictures by survive_the_vent("build"), and has its own dev mode (same 5 taps).
% See README.md next to this file.
%
% Files next to this one: assets/ (pictures and the Monocraft font; install the two .ttf files so the
% text fits), main.py and link.py (the Pico program), tablet/ (the web page's source), index.html.gz
% (the built page), sim/ (a simulated Pico for testing), calibration/ (what the dashboard saves).
%
% The game is K. Castelano's P2M4_Display_MV. The dashboard is J. Charron's belt_bench (written with a
% Claude Code agent), as is the tablet version and the merge into this file.

    mode = "play";
    args = varargin;
    if mod(numel(args), 2) == 1             % an odd number of arguments: the first is the mode
        mode = lower(string(args{1}));
        args(1) = [];
    end
    switch mode
        case "play"
            run_game(args{:});
        case "dev"
            dash = belt_bench(args{:});
            if nargout > 0, out = dash; end
        case "build"
            files = build_tablet();
            if nargout > 0, out = files; end
        case "test"
            run_game('UsePico', false, 'AutoPlay', 1, args{:});
        case "data"
            out = game_data();
        otherwise
            error('exhibit:mode', 'Unknown mode "%s". Use "dev", "build" or "test", or no mode to play.', mode);
    end
end

% =========================================================================================================
% THE GAME
% =========================================================================================================
function run_game(varargin)


% RUN_GAME  The game: tablet-display logic for our exhibit (K. Castelano's P2M4_Display_MV)
%
% - Display uses MATLAB uifigure
% - Long text is automatically shrunk to fit its box on screen.
% - Messages sent and received are printed in the Command Window
% - Status bars (armor/health/air/food) at the bottom start empty and fill
%   up as the snail gets through each stage
%
% PICO PROTOCOL
% - MATLAB sends one command per line (e.g. CAVE_ENTER), ending in a newline.
% - When the Pico has finished that command, it replies with a line that
%   starts with DONE (e.g. DONE or DONE:CAVE_ENTER).
% - Any other line from the Pico is printed and ignored.


    % ---------- CONSTANTS/CONFIG ----------
    % Options: survive_the_vent("Fullscreen", true, "Port", "tcp:192.168.4.1:7777", ...)
    opt = struct('Fullscreen', false, 'UsePico', true, 'Port', "", ...
                 'WifiAddress', "tcp:192.168.4.1:7777", 'AutoPlay', 0);
    for optIdx = 1:2:numel(varargin)
        opt.(char(varargin{optIdx})) = varargin{optIdx + 1};
    end
    FULLSCREEN = opt.Fullscreen;          % true on the exhibit screen
    AUTOPLAY   = opt.AutoPlay;            % 1, 2 or 3 = play one game by itself at that level (self test)

    APP_DIR   = fileparts(mfilename('fullpath'));
    ASSET_DIR = fullfile(APP_DIR, 'assets');

    % Everything the game says and sends is in game_data() below, so the tablet's browser version
    % (survive_the_vent("build")) is made from the same questions, stages and commands
    G = game_data();
    AGE_LABELS = G.ageLabels;

    % Pico connection
    % Pico connection: USB if a Pico is plugged in, otherwise WiFi (link.py on the Pico)
    USE_PICO          = opt.UsePico;   % false = simulate the Pico (no hardware needed)
    PICO_PORT         = string(opt.Port);   % "" = automatic: USB if a Pico is plugged in, otherwise WiFi at 192.168.4.1
    % or a USB port, e.g. "/dev/cu.usbmodem1101" or "COM5"
    % or a WiFi address, e.g. "tcp:192.168.1.42:7777"
    %   (the Pico prints it at start: "WIFI ... port 7777")
    PICO_WIFI_ADDRESS = string(opt.WifiAddress);  % used when no USB Pico is found
    % (the Pico's own network: join SurviveTheVent,
    %  password miamivice, on this tablet first)
    PICO_BAUD         = 115200;  % ignored by the Pico's USB port, any value works
    PICO_TIMEOUT      = G.picoTimeout;   % seconds to wait for DONE (RESET_ALL takes about 24 s)
    PICO_SIM_DELAY    = 0.8;     % seconds to pretend the Pico is busy (simulation only)

    MSG_MINING_START    = G.msgMining;
    MSG_RESET           = G.msgReset;
    STAGES              = G.stages;
    FINAL_TITLE         = G.finalTitle;
    FINAL_CORRECT_TITLE = G.finalCorrectTitle;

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
    TAP_GUARD   = G.tapGuard;   % seconds to ignore taps after a new screen appears

    % Status bars (HUD) along the bottom. Each bar is drawn from a pair of
    % icon strips in assets/ (<name>_full.png and <name>_empty.png, 10 icons).
    HUD_SLOTS      = 10;             % icons per bar
    HUD_SRC_PIXEL  = 5;              % the PNGs draw each art pixel as 5x5
    HUD_ART_PX     = 6.5;            % each art pixel drawn this big (design px)
    HUD_ROW_H      = 58.5;           % icon height = 9 art pixels * HUD_ART_PX
    HUD_ROW_TOP    = [790 862.5];    % top of row 1 and row 2
    HUD_FILL_PAUSE = G.hudFillPause;   % seconds between icons while a bar fills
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

    % ---------- CONNECT TO THE PICO ----------
    pico = [];                                             % connected in main(), once the window is up
    picoCleaner = onCleanup(@() release_pico());           %#ok<NASGU> frees the port however we exit
    musicPlayer = [];                                      % background music (audioplayer)
    oceanPlayer = [];                                      % background ocean sound (audioplayer)
    cueSounds  = struct();                                 % sounds for the Pico's cues, loaded when first heard
    cornerTaps = [];                                       % times of the taps on the top left corner (dev mode)
    atWelcome  = false;                                    % dev mode opens from the welcome screen only

    % ---------- STATE ----------
    selection = [];       % last tapped value (set by tap callbacks)
    shownTic  = tic;      % when the current screen appeared
    busy       = false;   % true while a screen is being drawn
    needRedraw = false;   % window resized while busy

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
                   'CloseRequestFcn', @(~,~) close_app(), ...
                   'WindowKeyPressFcn', @(~, e) on_key(e));
    fig.SizeChangedFcn = @(~,~) redraw_all();
    if FULLSCREEN
        fig.WindowState = 'fullscreen';
    end

    drawnow;
    redraw_all();

    % ---------- MAIN ----------
    try
        main();
    catch ME
        if strcmp(ME.identifier, 'exhibit:closed')
            return;                         % window was closed; exit quietly
        end
        release_pico();
        if isvalid(fig), delete(fig); end
        rethrow(ME);
    end

    function start_ocean()
        % Quiet ocean sound in the background, looping (assets/sounds/ocean.wav, if it is there)
        try
            f = fullfile(ASSET_DIR, 'sounds', 'ocean.wav');
            if isfile(f) && ~AUTOPLAY
                [y, fs] = audioread(f);
                oceanPlayer = audioplayer(0.35 * y, fs);    % AMBIENT_VOLUME in K. Castelano's game
                oceanPlayer.StopFcn = @(p, ~) ocean_again(p);
                play(oceanPlayer);
            end
        catch
        end
        % and the calm background music under it (assets/sounds/music.wav, made by tablet/make_music.py)
        try
            f = fullfile(ASSET_DIR, 'sounds', 'music.wav');
            if isfile(f) && ~AUTOPLAY
                [y, fs] = audioread(f);
                musicPlayer = audioplayer(0.3 * y, fs);
                musicPlayer.StopFcn = @(p, ~) ocean_again(p);
                play(musicPlayer);
            end
        catch
        end
    end

    function ocean_again(p)
        if isvalid(fig)
            play(p);
        end
    end

    function main()
        % Find the Pico (keeps looking until it answers), then start the hardware from a known state
        connect_with_retry();
        start_ocean();
        reset_exhibit();
        send_to_pico(['HELLO ' char(datetime('now'), 'yyyy-MM-dd HH:mm:ss')]);   % this computer's clock, for the play log
        wait_for_pico_done();

        % Play Again comes back to welcome screen
        while true
            % Every new game starts with empty status bars
            reset_hud();

            % Show the opening screen (5 taps on the top left corner, or Ctrl+D, open dev mode)
            if isequal(show_welcome(), 'dev')
                run_dev();
                continue;
            end

            % Ask the visitor for their age range
            level = select_age_range();
            playStart = datetime('now');        % a play runs from the age pick to the last Continue

            % Run the five question stages in order
            for k = 1:numel(STAGES)
                run_stage(STAGES(k), level, k);
            end

            % Final stage about deep-sea mining and conservation
            run_conservation_stage(level);

            % Tell the Pico about the finished play (its play log: http://192.168.4.1/log)
            playEnd = datetime('now');
            send_to_pico(sprintf('LOG %d %d %s %s', level, round(seconds(playEnd - playStart)), ...
                char(playStart, 'yyyy-MM-dd HH:mm:ss'), char(playEnd, 'yyyy-MM-dd HH:mm:ss')));
            wait_for_pico_done();

            % Return the exhibit to its starting state
            reset_exhibit();

            % Show the closing screen (waits for Play Again)
            show_end();
            if AUTOPLAY
                close_app();                % the self test plays one game
                return;
            end
        end
    end

    % ---------- AGE SELECTION ----------
    function level = select_age_range()
        show_screen(G.age.title, 'yellow', G.age.body, ...
                    AGE_LABELS, false, false);
        level = wait_for_selection(max(1, AUTOPLAY));   % button index = level 1, 2, or 3
    end

    % ---------- GENERIC QUESTION STAGE ----------
    function run_stage(stage, level, stageNum)
        % Pick the question for this stage at the selected difficulty
        q = get_question(stageNum, level, false);

        % Put the question on the tablet
        show_screen(stage.title, 'yellow', q.text, q.answers, false, false);

        answeredCorrectly = false;
        while ~answeredCorrectly
            answer = wait_for_selection(q.correctIdx);   % visitor picks an answer
            if q.allCorrect || answer == q.correctIdx
                answeredCorrectly = true;
            else
                % Wrong answer: hint-style message, gray out that button, try again
                ui.disabled = unique([ui.disabled, answer]);
                show_message(G.wrongMessage, 'yellow');
            end
        end
        show_message(G.correctMessage, 'green');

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
        % Send one command line to the Pico (reconnects once if the link dropped)
        check_open();
        stamp = datestr(now, 'HH:MM:SS');                     %#ok<TNOW1,DATST>
        fprintf('[%s] SEND -> %s\n', stamp, message);
        if isempty(pico), return; end
        try
            flush(pico, "input");        % drop old replies so only this command's DONE counts
            writeline(pico, message);
        catch ME
            warning('exhibit:picoLost', 'Lost the Pico (%s). Reconnecting...', ME.message);
            try, delete(pico); catch, end
            pico = connect_pico(USE_PICO, PICO_PORT, PICO_BAUD, PICO_WIFI_ADDRESS);
            writeline(pico, message);
        end
    end

    function wait_for_pico_done()
        % Wait for the Pico to reply DONE. Shows "Please wait..." meanwhile.
        % Taps are ignored while waiting. Gives up after PICO_TIMEOUT seconds.
        set_waiting(true);

        if isempty(pico)                        % simulation
            pause(PICO_SIM_DELAY);
            check_open();
            fprintf('           <- DONE (simulated)\n');
            set_waiting(false);
            return;
        end

        gotDone = false;
        t0 = tic;
        while ~gotDone && toc(t0) < PICO_TIMEOUT
            check_open();                       % stops here if the window was closed
            while pico.NumBytesAvailable > 0
                reply = readline(pico);
                if isempty(reply), break; end   % partial line; try again next loop
                reply = strtrim(string(reply));
                if startsWith(reply, "DONE")
                    fprintf('           <- %s\n', reply);
                    gotDone = true;
                    break;
                elseif ismember(reply, ["LUB" "DUB" "HIT" "VENT"])
                    play_cue(reply);            % the Pico's sound cue: play it now
                elseif strlength(reply) > 0
                    fprintf('           <- (ignored) %s\n', reply);
                end
            end
            pause(0.05);                        % lets the screen update
        end
        check_open();

        if ~gotDone
            warning('exhibit:picoTimeout', ...
                    'No DONE from the Pico after %g seconds. Continuing anyway.', PICO_TIMEOUT);
            if isa(pico, 'tcpclient')
                % over WiFi a silent link is usually a dead one (the tablet dropped off SurviveTheVent and
                % came back): connect again so the next command gets through
                try, delete(pico); catch, end
                try
                    pico = connect_pico(USE_PICO, PICO_PORT, PICO_BAUD, PICO_WIFI_ADDRESS);
                catch ME
                    pico = [];
                    warning('exhibit:picoLost', 'Could not reconnect to the Pico (%s).', ME.message);
                end
            end
        end
        set_waiting(false);
    end

    function play_cue(name)
        % Sound for a cue from the Pico (LUB, DUB, HIT, VENT): the team's recording if it is in
        % assets/sounds/ (<cue>.mp3 or .wav), otherwise a sound made here
        try
            key = char(lower(name));
            if strcmp(key, 'hit'), key = 'clang'; end      % the claw's sound file is clang.wav
            if ~isfield(cueSounds, key)
                cueSounds.(key) = load_cue(fullfile(ASSET_DIR, 'sounds'), key);
            end
            c = cueSounds.(key);
            sound(0.9 * c.y, c.fs);             % EFFECT_VOLUME in K. Castelano's game
        catch
        end                                     % no sound device: the game goes on without it
    end

    function play_tap()
        % Button press: the click in assets/sounds/tap.wav (trimmed to start at once)
        try
            if AUTOPLAY, return; end
            if ~isfield(cueSounds, 'tap')
                cueSounds.tap = load_cue(fullfile(ASSET_DIR, 'sounds'), 'tap');
            end
            sound(0.8 * cueSounds.tap.y, cueSounds.tap.fs);
        catch
        end
    end

    function play_tick(icon)
        % Blip as status-bar icon number icon fills: tick.wav, one step higher per icon (K. Castelano's
        % TICK_STEPS, in semitones; resampling makes it higher and shorter)
        TICK_STEPS = [0 2 4 7 9 12 14 16 19 21];
        try
            if ~isfield(cueSounds, 'tick')
                cueSounds.tick = load_cue(fullfile(ASSET_DIR, 'sounds'), 'tick');
            end
            if AUTOPLAY || icon > numel(TICK_STEPS), return; end
            y = mean(cueSounds.tick.y, 2) * 0.6;
            n = numel(y);
            yi = interp1(1:n, y, 1:2 ^ (TICK_STEPS(icon) / 12):n, 'linear').';
            sound(min(1, max(-1, yi)), cueSounds.tick.fs);
        catch
        end
    end

    function release_pico()
        % Turn the hardware off and hand the port back (safe to call twice)
        try
            if isempty(pico), return; end
        catch
            return;                     % MATLAB already cleared it while exiting
        end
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

    % ---------- SCREENS ----------
    function val = show_welcome()
        show_screen(G.welcome.title, 'yellow', G.welcome.body, ...
                    {G.welcome.button}, false, true);
        atWelcome = true;
        val = wait_for_selection();
        atWelcome = false;
    end

    % ---------- DEV MODE (the belt bench dashboard) ----------
    function run_dev()
        % Hand the Pico to the belt bench dashboard; when its window closes, take the Pico back
        port = PICO_PORT;
        if isa(pico, 'tcpclient')
            port = "tcp:" + string(pico.Address) + ":" + pico.Port;
        elseif ~isempty(pico)
            port = string(pico.Port);
        end
        show_screen('DEV MODE', 'yellow', ...
                    'The belt bench dashboard is open. Close it to come back to the game.', ...
                    {}, false, true);
        release_pico();
        pause(0.5);                             % let the port close before the dashboard opens it
        try
            dash = belt_bench('Port', port);
            waitfor(dash);
        catch ME
            warning('exhibit:dev', 'The dashboard stopped (%s).', ME.message);
        end
        check_open();
        connect_with_retry();
        reset_exhibit();
    end

    function connect_with_retry()
        % Open the link to the Pico. If it isn't there yet, say so on screen and keep trying.
        while true
            check_open();
            try
                pico = connect_pico(USE_PICO, PICO_PORT, PICO_BAUD, PICO_WIFI_ADDRESS);
                return;
            catch ME
                fprintf('Pico: %s\n', ME.message);
                show_screen(G.welcome.title, 'yellow', ...
                            ['Looking for the exhibit... Plug the Pico in, or join the WiFi ' ...
                             'network SurviveTheVent (password miamivice).'], {}, false, true);
                pause(3);
            end
        end
    end

    function on_corner()
        % 5 taps on the top left corner within 3 seconds, on the welcome screen, open dev mode
        t = now * 86400;                        %#ok<TNOW1>
        cornerTaps = [cornerTaps(t - cornerTaps < 3), t];
        if numel(cornerTaps) >= 5 && atWelcome && ~ui.waiting
            cornerTaps = [];
            set_selection('dev');
        end
    end

    function on_key(e)
        % Ctrl+D on the welcome screen also opens dev mode (for a keyboard)
        if atWelcome && ~ui.waiting && strcmp(e.Key, 'd') && any(strcmp(e.Modifier, 'control'))
            set_selection('dev');
        end
    end

    function show_fact(title, body)
        % Green "correct" screen with a Continue button
        show_screen(title, 'green', body, {'CONTINUE'}, true, true);
        wait_for_selection();
    end

    function show_end()
        % I don't like how this sounds, we need to make it say anything
        % else really
        show_screen(G.end.title, 'yellow', G.end.body, ...
                    {G.end.button}, false, true);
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

            % Invisible corner target for dev mode (see on_corner)
            hit = uiimage(fig, 'ImageSource', HIT_PNG, 'Position', to_pos(g, px_rect(g, [0 0 140 140])), ...
                          'ScaleMethod', 'stretch', 'ImageClickedFcn', @(~,~) on_corner());
            screenObjs(end+1) = hit;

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
        play_tap();                             % soft bubble pop
        set_selection(idx);
    end

    function set_selection(val)
        selection = val;
        uiresume(fig);
    end

    function val = wait_for_selection(autoIdx)
        % autoIdx: the button the self test (AutoPlay) presses here
        selection = [];
        if AUTOPLAY
            pause(TAP_GUARD + 0.1);
            check_open();
            if nargin < 1, autoIdx = 1; end
            val = autoIdx;
            return;
        end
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
        try, oceanPlayer.StopFcn = []; stop(oceanPlayer); catch, end
        try, musicPlayer.StopFcn = []; stop(musicPlayer); catch, end
        release_pico();                         % hardware off, port freed
        delete(fig);                            % also releases uiwait
    end
end

% ---------- LOCAL (NON-NESTED) FUNCTIONS ----------
function pico = connect_pico(usePico, portName, baud, wifiAddr)
% Open the link to the Pico W: USB if it is plugged in, otherwise WiFi
% (needs link.py on the Pico). Returns [] to simulate it.
pico = [];
if ~usePico
    fprintf('Pico: SIMULATED (UsePico = false)\n');
    return;
end
portName = string(portName);

if startsWith(portName, "tcp:")
    pico = open_wifi(extractAfter(portName, 4));          % WiFi address given
elseif strlength(portName) > 0
    pico = open_usb(portName, baud);                      % USB port given
else
    usbPort = find_usb_pico();                            % automatic
    if strlength(usbPort) > 0
        pico = open_usb(usbPort, baud);
    else
        % no Pico on USB: WiFi, on the Pico's own network (the tablet joins SurviveTheVent first)
        fprintf('Pico: no USB Pico found, trying WiFi at %s\n', extractAfter(string(wifiAddr), 4));
        pico = open_wifi(extractAfter(string(wifiAddr), 4));
    end
end
configureTerminator(pico, "LF");
flush(pico);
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
    error('exhibit:noPico', ['Could not open %s (%s). Is Thonny still connected ' ...
        'to the Pico?'], portName, ME.message);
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
    error('exhibit:noPico', ['Could not reach the Pico over WiFi at %s:%d (%s).\n' ...
        'Plug it in by USB, join the SurviveTheVent network (password miamivice), ' ...
        'or give the address with "Port", "tcp:IP:7777". "UsePico", false simulates it.'], host, port, ME.message);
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

function c = load_cue(folder, key)
% One cue's sound: folder/<key>.mp3 or .wav if there, otherwise made here (heartbeat thumps, a metal
% clang for the claw, a low rumble for the vent)
    for ext = {'.mp3', '.wav'}
        f = fullfile(folder, [key ext{1}]);
        if isfile(f)
            [c.y, c.fs] = audioread(f);
            return;
        end
    end
    fs = 22050;
    switch key
        case {'lub', 'dub'}
            d = 0.22 - 0.06 * strcmp(key, 'dub');  t = (0:1 / fs:d).';
            f0 = 90 + 30 * strcmp(key, 'dub');
            y = 0.9 * sin(2 * pi * cumsum(f0 * (0.45 .^ (t / d))) / fs) .* exp(-t / (d / 4));
        case {'tick', 'tap'}
            t = (0:1 / fs:0.05).';
            y = 0.4 * sin(2 * pi * 1200 * t) .* exp(-t / 0.01);
        case {'hit', 'clang'}
            t = (0:1 / fs:0.5).';
            y = zeros(size(t));
            for f0 = [820 1370 2140 3180]
                y = y + 0.2 * sin(2 * pi * f0 * t) .* exp(-t / 0.12);
            end
            y(1:round(0.02 * fs)) = y(1:round(0.02 * fs)) + 0.3 * (2 * rand(round(0.02 * fs), 1) - 1);
        otherwise                               % vent
            t = (0:1 / fs:2.4).';
            y = filter(0.03, [1 -0.97], 2 * rand(size(t)) - 1) + 0.25 * sin(2 * pi * 48 * t);
            y = 0.8 * y .* min(1, t / 0.5) .* min(1, (2.4 - t) / 0.8);
    end
    c.y = y;  c.fs = fs;
end

function G = game_data()
% Everything the game says and sends: the Pico commands, the stages, the fixed screens and the question
% bank. run_game uses it, and survive_the_vent("build") writes it into the tablet's browser version.
    % Age buttons, in order: button 1 -> level 1, 2 -> level 2, 3 -> level 3
    AGE_LABELS = {'6 to 7', '8 to 9', '10+'};

    % Messages the display sends to the Pico
    MSG_CAVE_ENTER       = 'CAVE_ENTER';        % snail into cave, stop, light cave LEDs
    MSG_CAVE_LEDS_CHANGE = 'CAVE_LEDS_CHANGE';  % brighten/change/flash cave LEDs
    MSG_EXIT_TO_HEART    = 'MOVE_HEART_STOP';   % snail out of cave to heart stop
    MSG_HEART_BEAT       = 'HEART_LEDS_BEAT';   % flash heart LEDs like a heartbeat
    MSG_TO_CRAB          = 'MOVE_CRAB_STOP';    % snail to armor-up/crab stop
    MSG_CLAW_STRIKE      = 'CLAW_STRIKE_3';     % crab claw strikes snail 3 times
    MSG_TO_HOME          = 'MOVE_HOME_STOP';    % snail to the approach stop, just outside the vent
    MSG_VENT_LEDS        = 'VENT_LEDS_ON';      % snail into the vent, then light the vent LEDs
    MSG_MINING_START     = 'MINING_START';      % light mining machine, move toward vent
    MSG_RESET            = 'RESET_ALL';         % all LEDs off, steppers to start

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

    G = struct();
    G.ageLabels         = AGE_LABELS;
    G.welcome           = struct('title', 'SURVIVE THE VENT', ...
                                 'body', 'Help the scaly foot snail reach its home!', 'button', 'START');
    G.age               = struct('title', 'HOW OLD ARE YOU?', 'body', 'Pick your age group.');
    % I don't like how this sounds, we need to make it say anything
    % else really
    G.end               = struct('title', 'YOU CAN HELP!', ...
                                 'body', 'Protect the snails by learning about their adaptations and sharing what you know.', ...
                                 'button', 'PLAY AGAIN');
    G.wrongMessage      = 'Not quite, try again!';
    G.correctMessage    = 'Correct, well done!';
    G.stages            = STAGES;
    G.finalTitle        = FINAL_TITLE;
    G.finalCorrectTitle = FINAL_CORRECT_TITLE;
    G.msgMining         = MSG_MINING_START;
    G.msgReset          = MSG_RESET;
    G.picoTimeout       = 40;      % seconds to wait for DONE (RESET_ALL takes about 24 s)
    G.tapGuard          = 0.7;     % seconds to ignore taps after a new screen appears
    G.hudFillPause      = 0.15;    % seconds between icons while a bar fills
    G.bank              = question_bank();      % {stage, level}
end

function files = build_tablet()
% Makes the tablet's browser version of the game: tablet/tablet_template.html with the game data and the
% pictures and fonts written into it, as index.html (to look at) and index.html.gz (what the Pico serves;
% dev mode's "upload bench build" copies it to the Pico with main.py and link.py).
    here = fileparts(mfilename('fullpath'));
    G = game_data();
    % the question bank as rows of stages, so it becomes an array of arrays
    bank = cell(1, size(G.bank, 1));
    for s = 1:size(G.bank, 1)
        row = cell(1, size(G.bank, 2));
        for l = 1:size(G.bank, 2)
            q = G.bank{s, l};
            row{l} = struct('text', char(q.text), 'answers', {cellstr(q.answers)}, ...
                            'correctIdx', q.correctIdx, 'funFact', char(q.funFact));
        end
        bank{s} = row;
    end
    G.bank = bank;
    page = fileread(fullfile(here, 'tablet', 'tablet_template.html'));
    page = strrep(page, '{{game_data}}', jsonencode(G));
    MIME = struct('png', 'image/png', 'jpg', 'image/jpeg', 'woff', 'font/woff', 'mp4', 'video/mp4');
    % sounds are optional: assets/sounds/<cue>.mp3 or .wav if the team's recordings are there
    cues = unique(regexp(page, '(?<=\{\{sound:)[^}]+(?=\}\})', 'match'));
    for n = 1:numel(cues)
        uri = '';
        % the small mp3 made for the Pico (tablet/sounds) first, then the recording itself
        tries = {fullfile(here, 'tablet', 'sounds', [cues{n} '.wav']), ...
                 fullfile(here, 'tablet', 'sounds', [cues{n} '.mp3']), ...
                 fullfile(here, 'assets', 'sounds', [cues{n} '.mp3']), ...
                 fullfile(here, 'assets', 'sounds', [cues{n} '.wav'])};
        for f = tries
            if isfile(f{1})
                fid = fopen(f{1}, 'r'); bytes = fread(fid, Inf, '*uint8'); fclose(fid);
                if endsWith(f{1}, '.mp3'), kind = 'audio/mpeg'; else, kind = 'audio/wav'; end
                uri = ['data:' kind ';base64,' matlab.net.base64encode(bytes)];
                break;
            end
        end
        page = strrep(page, ['{{sound:' cues{n} '}}'], uri);
    end
    names = unique(regexp(page, '(?<=\{\{asset:)[^}]+(?=\}\})', 'match'));
    for n = 1:numel(names)
        f = fullfile(here, 'assets', names{n});
        if ~isfile(f), f = fullfile(here, 'tablet', names{n}); end
        fid = fopen(f, 'r');
        if fid < 0, error('exhibit:build', 'Missing %s (looked in assets/ and tablet/).', names{n}); end
        bytes = fread(fid, Inf, '*uint8');
        fclose(fid);
        [~, ~, ext] = fileparts(names{n});
        uri = ['data:' MIME.(ext(2:end)) ';base64,' matlab.net.base64encode(bytes)];
        page = strrep(page, ['{{asset:' names{n} '}}'], uri);
    end
    out = fullfile(here, 'index.html');
    fid = fopen(out, 'w', 'n', 'UTF-8');
    fwrite(fid, unicode2native(page, 'UTF-8'));
    fclose(fid);
    gz = gzip(out);
    d = dir(gz{1});
    fprintf('Tablet game built: %s (%d bytes for the Pico). Upload it from dev mode with "upload bench build".\n', gz{1}, d.bytes);
    files = {out, gz{1}};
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
    bank{2,1} = make_q('The Scaly-Foot Snail is feeling hungry! What should it eat?', {'Fish','Bacteria','Krill'}, 2, "Yum! In fact, tiny bacteria live inside the snail's body and make food for it!");     % need to fill in questions/answers for P2M5!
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

% =========================================================================================================
% DEV MODE: THE BELT BENCH DASHBOARD
% =========================================================================================================
function out = belt_bench(varargin)
% BELT_BENCH  Dev mode: the belt drive test bench for Survive the Vent. Shows where the snail and the drill carriage
% are, jogs them, moves the stops, times every game command, and saves what you find.
%
% Needs the bench build of the Pico program (m5/firmware/bench/main.py) on the Pico W as main.py:
%   1. If the Pico runs the game main.py instead, the window says so and offers "upload bench build",
%      which saves the Pico's main.py to the calibration folder and copies the bench build over the
%      raw REPL. (MicroPico > Upload File to Board does the same from VS Code.)
%   2 . Put the snail at spawn and the drill parked. The Pico counts from wherever they are when its
%      program starts.
%   3. Run belt_bench. It finds the Pico by itself (USB vendor 2E8A) and connects:
%      - If MicroPico in VS Code has the port, it asks MicroPico to disconnect. That needs the Pico
%        handoff extension (m5/firmware/bench/pico-handoff, install with its install.sh). Without
%        it, click "Pico Connected" in the VS Code status bar.
%      - If another MATLAB has the port (usually one VS Code restarted and left running), it shows which
%        one and offers to quit it. A connection an earlier belt_bench window left open in this MATLAB is
%        closed by itself; any other open connection here (the game, the Command Window) only if you agree.
%      - If the Pico program doesn't answer (MicroPico stops it whenever it connects), it restarts it,
%        which zeros both belts where the carriages are.
%      - If the Pico resets or is unplugged, it reconnects when the Pico is back.
%   Opened from the game's dev mode it uses the game's link: USB, or WiFi (tcp:192.168.4.1:7777 on the
%   Pico's own network SurviveTheVent). Over WiFi everything works except upload and restart, which need
%   the USB cable. By itself (survive_the_vent("dev")) it looks for the Pico on USB.
%   "give to vs code" closes the port and tells MicroPico to connect, so you can upload again. "connect"
%   takes it back. Cmd+Q (or Cmd+W, or closing the window) stops the belts and quits. The port is left
%   free for other programs, such as the final MATLAB program.
%P
% Tracks: filled triangle = where the Pico counted the carriage to be, hollow = where it is headed,
% gray dotted lines = stops, dark dashed lines = soft limits. Click a track to send that carriage there.
% Keys (click an empty part of the window first): left/right arrows jog the snail, down/up jog the
% drill, by the Key step amount. Esc stops. Cmd+Q quits from anywhere in the window.
%
% Calibrating a stop: select it in the Stops table, Go to stop, jog until the carriage lines up, then
% Stop = carriage here. Save to Pico keeps settings and stops on the Pico (calib.json, read at power up).
% Claw sweep: claw up deg and claw strike deg, each with -5 -1 +1 +5 nudges and a set button. The claw
% moves to the angle each time one is sent (lower = down on this crab), and a belt move raises it back
% to claw up first. CLAW_STRIKE_3 runs the sweep. Save to Pico keeps them too.
% Drill motor: set the power in % (up to 50, the S8050 cap in main.py), then spin runs the motor for the
% seconds given; stop (esc) ends it.
% Arcade buttons (CAVE GP17, HEART GP18, CRAB GP22, each to GND): the lamps after "run whole game" turn
% green while a button is held, and each press is logged. Between games (after RESET_ALL) a press also
% lights its part on the Pico: CAVE the bacteria, HEART a heartbeat, CRAB one claw swipe.
% Save files writes a JSON record, the timing table and a snippet for the main program into a
% calibration folder next to this file.
%
% Positions are counted steps, not measured. If a carriage skips steps the picture is off until it is
% zeroed again. Quitting with calibration changes that were never saved writes them to the
% calibration folder first.
%
% Options (name, value): "Port" (use this port instead of looking for the Pico; "tcp:HOST:PORT" talks to
% the simulator in sim/), "AutoConnect" (default true), "Usb" (default true; false ignores USB Picos, for
% tests), "SaveFolder", "Visible" ('on'/'off').
% upload bench build copies main.py, link.py and index.html.gz (the tablet game, from
% survive_the_vent("build")) to the Pico.
% f = belt_bench(...) returns the window. getappdata(fig, 'api') has send(cmd), restart() and state()
% for scripting from the Command Window, e.g. api.send("JOG SNAIL 5"). Running belt_bench again closes
% the old window first.

% ---------- options ----------
opt = struct('Port', "", 'AutoConnect', true, 'Usb', true, ...
    'SaveFolder', fullfile(fileparts(mfilename('fullpath')), 'calibration'), 'Visible', 'on');
for a = 1:2:numel(varargin)
    opt.(char(varargin{a})) = varargin{a + 1};
end
delete(findall(groot, 'Type', 'figure', 'Tag', 'belt_bench'));   % one window: the old one lets go of the port

% ---------- constants ----------
BELT = ["SNAIL" "MINE"];                   % names the Pico uses
BENCH_OPS = ["POS" "GET" "JOG" "GOTO" "ZERO" "SET" "STOP" "SAVE" "FORGET" "DRILL" "VENTTEST"];   % only the bench build has these
LABEL = ["Snail" "Drill"];                 % names on screen
DRILL_MAX = 50;                            % drill duty cap in %, same as DRILL_MAX in main.py (S8050 switch)
BUTTON_NAMES = ["CAVE" "HEART" "CRAB"];    % arcade buttons, as the Pico reports them (BTN <name> 1/0)
ZERO_NAME = ["spawn" "parked"];
SNAIL_NAMES = ["spawn" "cave" "heart" "crab" "approach" "vent"];
SNAIL_DEFAULT = [0 110 250 370 440 500];   % main.py values before calibration
MINE_NAMES = ["parked" "out"];
MINE_DEFAULT = [0 285];
GAME = ["CAVE_ENTER" "CAVE_LEDS_CHANGE" "MOVE_HEART_STOP" "HEART_LEDS_BEAT" "MOVE_CRAB_STOP" ...
    "CLAW_STRIKE_3" "MOVE_HOME_STOP" "VENT_LEDS_ON" "MINING_START" "RESET_ALL"];
JOG_STEPS = [-50 -10 -1 -0.2 0.2 1 10 50];
XL = [-25 545; -25 310];                   % track plot ranges (mm)
% xicarus look: black, white (secondary text at 75, 55 and 35 percent), one terminal green, monospace,
% lowercase interface labels
BLACK = [0 0 0]; WHITE = [1 1 1]; W75 = [0.75 0.75 0.75]; W55 = [0.55 0.55 0.55]; W35 = [0.35 0.35 0.35];
GREEN = [48 231 65] / 255;
MONO = 'Courier New';
for f = {'Menlo', 'Monaco', 'Consolas', 'Courier New'}
    if any(strcmpi(listfonts, f{1}))
        MONO = f{1};
        break;
    end
end

% ---------- state ----------
p = [];                     % serialport, empty when not connected
wantLink = false;           % keep connected: connect when the Pico shows up, reconnect after resets
linkPort = "";              % port of the current (or last) connection
linkGen = 0;                % counts connections, so a timer from an old one does nothing
linkTimer = [];             % 1 s timer that does the connecting
asked = false;              % asked MicroPico to let go of the port and haven't connected since
askedAt = uint64(0);        % tic of that request
freeAsked = "";             % port blocker already asked about ("pid:N" or "this:PORT"), so it asks once
fixOpen = false;            % that question is on screen
fixAction = [];             % what its yes button does
myPids = [];                % this MATLAB's own processes: never a blocker, never offered for quitting
waitNote = "";              % last waiting message logged (the 1 s retries log each one once)
reqCount = 0;               % requests written for the Pico handoff extension
programUp = false;          % a program answered (DONE or READY) on this connection
picoProgram = "unknown";    % "bench" (the bench build answered GET), "game" (no bench commands), "unknown"
offeredUpload = false;      % offered to upload the bench build on this connection already
uploading = false;          % copying bench/main.py to the Pico: nothing else is sent meanwhile
autoRestarted = false;      % restarted the program once on this connection already
dirty = false;              % calibration changed or timed since the last save files
closing = false;
[~, TIMER_TAG] = fileparts(tempname);       % this window's timers, so quitting stops all of them
TIMER_TAG = ['belt_bench_' TIMER_TAG];
rx = '';                    % received characters not yet ending in a newline
busy = false;               % a command is out and its DONE has not come back
current = "";               % that command
t0 = uint64(0);             % tic when it went out
queue = strings(0, 1);      % commands waiting for the current one to finish
moveSec = 0;                % belt time the Pico reported (MOVE lines) for the current command
errText = "";               % ERR line for the current command
pos = [0 0];                % snail, drill (mm from zero)
tgt = [NaN NaN];            % where each is headed during a move
snailStops = SNAIL_DEFAULT;
mineStops = MINE_DEFAULT;
cfg = struct();             % settings as the Pico last reported them
timing = cell(0, 5);        % time, command, total s, belt s, result
testBelt = 1; testDist = NaN; testSpm = NaN; newSpm = NaN;   % steps per mm check
stopMarks = {gobjects(0), gobjects(0)};
limMarks = {gobjects(0), gobjects(0)};

% ---------- window ----------
% sized to the screen: a laptop loses about 160 points to the menu bar, title bar and dock, and macOS
% squeezes a taller window, which used to cut off the bottom rows
scr = get(groot, 'ScreenSize');
winH = min(860, max(620, scr(4) - 160));
winW = min(1360, scr(3) - 40);
fig = uifigure('Name', 'belt bench / survive the vent', ...
    'Position', [20, max(20, scr(4) - winH - 70), winW, winH], ...
    'Visible', opt.Visible, 'Tag', 'belt_bench', 'CloseRequestFcn', @(~, ~) onClose(), ...
    'DeleteFcn', @(~, ~) shutdown(), 'WindowKeyPressFcn', @(~, e) onKey(e));
% fixed rows add up to about 690; timing and log get the rest. If the window is made shorter than
% that, the window scrolls instead of hiding controls.
g = uigridlayout(fig, [6 1], 'RowHeight', {34, 100, 90, 318, 96, '1x'}, 'Padding', [8 8 8 8], ...
    'RowSpacing', 6, 'Scrollable', 'on');

% row 1: connection bar
bar = uigridlayout(g, [1 8], 'ColumnWidth', {32, 230, 70, 140, 160, 160, '1x', 120}, 'Padding', [0 0 0 0]);
uilabel(bar, 'Text', 'port');
portDrop = uidropdown(bar, 'Items', {''}, 'Editable', 'on', 'Tag', 'portDrop', ...
    'Tooltip', '(wired) = Pico on USB, (simulator) = sim/ on this computer');
uibutton(bar, 'Text', 'refresh', 'ButtonPushedFcn', @(~, ~) refreshPorts());
connectBtn = uibutton(bar, 'Text', 'connect', 'Tag', 'connectBtn', ...
    'Tooltip', 'give to vs code: close the port and let MicroPico connect. connect: take it back.', ...
    'ButtonPushedFcn', @(~, ~) toggleConnect());
uibutton(bar, 'Text', 'restart pico program', 'Tag', 'restartBtn', ...
    'ButtonPushedFcn', @(~, ~) confirmRestart());
uibutton(bar, 'Text', 'upload bench build', 'Tag', 'uploadBtn', ...
    'Tooltip', 'copy bench/main.py to the Pico as main.py; the current main.py is saved to the calibration folder first', ...
    'ButtonPushedFcn', @(~, ~) confirmUpload());
statusLbl = uilabel(bar, 'Text', 'Not connected', 'FontWeight', 'bold');
stopBtn = uibutton(bar, 'Text', 'stop (esc)', 'Tag', 'stopBtn', 'FontWeight', 'bold', ...
    'ButtonPushedFcn', @(~, ~) stopNow());

% rows 2 and 3: the tracks
ax = gobjects(1, 2); car = gobjects(1, 2); tgtMark = gobjects(1, 2); posTxt = gobjects(1, 2);
for k = 1:2
    ax(k) = uiaxes(g);
    hold(ax(k), 'on');
    ax(k).XLim = XL(k, :);
    ax(k).YLim = [0 1];
    ax(k).YTick = [];
    ax(k).Box = 'on';
    ax(k).Toolbar.Visible = 'off';
    disableDefaultInteractivity(ax(k));
    xlabel(ax(k), sprintf('%s belt: mm from %s (click to send it there)', lower(LABEL(k)), ZERO_NAME(k)));
    ax(k).ButtonDownFcn = @(src, ~) clickTrack(k, src);
    plot(ax(k), XL(k, :), [0.32 0.32], '-', 'Color', W35, 'LineWidth', 6, 'HitTest', 'off');
    tgtMark(k) = plot(ax(k), NaN, 0.55, 'v', 'MarkerSize', 14, 'LineWidth', 1.5, 'Color', GREEN, ...
        'HitTest', 'off');
    car(k) = plot(ax(k), 0, 0.55, 'v', 'MarkerSize', 16, 'MarkerFaceColor', GREEN, ...
        'MarkerEdgeColor', GREEN, 'HitTest', 'off');
    posTxt(k) = text(ax(k), 0, 0.84, '0.0', 'HorizontalAlignment', 'center', 'FontWeight', 'bold', ...
        'HitTest', 'off');
end

% row 4: jog, stops, settings
mid = uigridlayout(g, [1 3], 'ColumnWidth', {440, 400, '1x'}, 'Padding', [0 0 0 0]);

jp = uipanel(mid, 'Title', 'jog');
jg = uigridlayout(jp, [8 9], 'RowHeight', {22, 30, 22, 30, 26, 26, 26, 26}, ...
    'ColumnWidth', repmat({'1x'}, 1, 9), 'Padding', [6 6 6 6], 'RowSpacing', 5, 'ColumnSpacing', 4);
posBig = gobjects(1, 2);
for k = 1:2
    r = 2 * k - 1;
    posBig(k) = uilabel(jg, 'Text', sprintf('%s  0.00 mm', lower(LABEL(k))), 'FontWeight', 'bold', 'FontSize', 14);
    posBig(k).Layout.Row = r; posBig(k).Layout.Column = [1 6];
    zb = uibutton(jg, 'Text', 'zero here', 'Tag', "zero_" + BELT(k), 'ButtonPushedFcn', @(~, ~) zeroBelt(k));
    zb.Layout.Row = r; zb.Layout.Column = [7 9];
    for i = 1:numel(JOG_STEPS)
        jb = uibutton(jg, 'Text', sprintf('%+g', JOG_STEPS(i)), ...
            'Tag', sprintf('jog_%s_%+g', BELT(k), JOG_STEPS(i)), ...
            'ButtonPushedFcn', @(~, ~) jog(k, JOG_STEPS(i)));
        jb.Layout.Row = r + 1; jb.Layout.Column = i + (i > 4);
    end
    hb = uibutton(jg, 'Text', 'go 0', 'Tag', "home_" + BELT(k), 'ButtonPushedFcn', @(~, ~) gotoMm(k, 0));
    hb.Layout.Row = r + 1; hb.Layout.Column = 5;
end
lb = uilabel(jg, 'Text', 'key step (mm)'); lb.Layout.Row = 5; lb.Layout.Column = [1 3];
keyStep = uidropdown(jg, 'Items', {'0.2', '1', '5', '10'}, 'Value', '1');
keyStep.Layout.Row = 5; keyStep.Layout.Column = [4 5];
limitsChk = uicheckbox(jg, 'Text', 'soft limits', 'Value', true);
limitsChk.Layout.Row = 5; limitsChk.Layout.Column = [6 9];
limFields = gobjects(2, 2);
LIM_DEFAULT = [-10 510; -10 292];
for k = 1:2
    lb = uilabel(jg, 'Text', sprintf('%s limits', lower(LABEL(k))));
    lb.Layout.Row = 5 + k; lb.Layout.Column = [1 3];
    for e = 1:2
        limFields(k, e) = uieditfield(jg, 'numeric', 'Value', LIM_DEFAULT(k, e), ...
            'ValueChangedFcn', @(~, ~) drawLimits());
        limFields(k, e).Layout.Row = 5 + k; limFields(k, e).Layout.Column = 2 * e + [2 3];
    end
    lb = uilabel(jg, 'Text', 'mm'); lb.Layout.Row = 5 + k; lb.Layout.Column = 8;
end
% drill motor: power is a Pico setting (DRILL_PCT, capped at DRILL_MAX = 50 % in main.py so the S8050
% drill transistor survives a jam); spin runs it for the seconds given, and stop (esc) ends it early
cfgFields = struct();
lb = uilabel(jg, 'Text', 'drill motor %'); lb.Layout.Row = 8; lb.Layout.Column = [1 3];
h = uieditfield(jg, 'numeric', 'Limits', [1 DRILL_MAX], 'ValueDisplayFormat', '%.0f', 'AllowEmpty', 'on', ...
    'Value', [], 'Tag', 'cfg_DRILL_PCT', 'ValueChangedFcn', @(src, ~) setNum('DRILL_PCT', src.Value));
h.Layout.Row = 8; h.Layout.Column = [4 5];
cfgFields.DRILL_PCT = h;
lb = uilabel(jg, 'Text', 'for s', 'HorizontalAlignment', 'right'); lb.Layout.Row = 8; lb.Layout.Column = 6;
drillSecField = uieditfield(jg, 'numeric', 'Value', 3, 'Limits', [0.5 30], 'Tag', 'drillSecField');
drillSecField.Layout.Row = 8; drillSecField.Layout.Column = 7;
db = uibutton(jg, 'Text', 'spin', 'Tag', 'drillSpinBtn', ...
    'ButtonPushedFcn', @(~, ~) sendIdle(sprintf('DRILL %g', drillSecField.Value)));
db.Layout.Row = 8; db.Layout.Column = [8 9];

sp = uipanel(mid, 'Title', 'stops (edit mm, or jog there + set = here)');
sg = uigridlayout(sp, [3 3], 'RowHeight', {'1x', 28, 28}, 'Padding', [6 6 6 6], 'RowSpacing', 5);
stopTbl = uitable(sg, 'ColumnName', {'belt', 'stop', 'mm', 'code default'}, 'RowName', {}, ...
    'ColumnEditable', [false false true false], 'ColumnFormat', {'char', 'char', 'char', 'numeric'}, ...
    'SelectionType', 'row', 'Multiselect', 'off', 'Tag', 'stopTbl', ...
    'CellEditCallback', @(src, e) onStopEdit(src, e));
stopTbl.Layout.Row = 1; stopTbl.Layout.Column = [1 3];
addStyle(stopTbl, uistyle('HorizontalAlignment', 'right'), 'column', 3);
uibutton(sg, 'Text', 'go to stop', 'Tag', 'goStopBtn', 'ButtonPushedFcn', @(~, ~) goSelected());
uibutton(sg, 'Text', 'set = here', 'Tag', 'setHereBtn', 'ButtonPushedFcn', @(~, ~) setHere());
uibutton(sg, 'Text', 'get from pico', 'ButtonPushedFcn', @(~, ~) send("GET"));
uibutton(sg, 'Text', 'save to pico', 'Tag', 'savePicoBtn', 'ButtonPushedFcn', @(~, ~) send("SAVE"));
uibutton(sg, 'Text', 'save files', 'Tag', 'saveFilesBtn', 'ButtonPushedFcn', @(~, ~) saveFiles());
uibutton(sg, 'Text', 'delete pico save', 'ButtonPushedFcn', @(~, ~) send("FORGET"));

stp = uipanel(mid, 'Title', 'settings (sent to the pico as soon as you change one)');
sgr = uigridlayout(stp, [10 4], 'RowHeight', repmat({22}, 1, 10), 'ColumnWidth', {'1.5x', '1x', '1.5x', '1x'}, ...
    'Padding', [6 6 6 6], 'RowSpacing', 4);
NUM = {'SPEED', 'speed mm/s', [1 60], '%.1f'; 'RETURN_SPEED', 'reset mm/s', [1 60], '%.1f'; ...
    'CREEP', 'start mm/s', [0.5 15], '%.1f'; 'ACCEL', 'accel mm/s^2', [5 500], '%.0f'; ...
    'SNAIL_AMPS', 'snail amps', [0.1 1], '%.2f'; 'MINE_AMPS', 'drill amps', [0.1 1], '%.2f'; ...
    'SNAIL_SPM', 'snail steps/mm', [2 10], '%.4f'; 'MINE_SPM', 'drill steps/mm', [2 10], '%.4f'};
for i = 1:size(NUM, 1)
    r = ceil(i / 2); c = 2 * mod(i - 1, 2) + 1;
    lb = uilabel(sgr, 'Text', NUM{i, 2}); lb.Layout.Row = r; lb.Layout.Column = c;
    key = NUM{i, 1};
    % blank until the Pico reports its value (GET), so nothing on screen looks like a reading it isn't
    h = uieditfield(sgr, 'numeric', 'Limits', NUM{i, 3}, 'ValueDisplayFormat', NUM{i, 4}, ...
        'AllowEmpty', 'on', 'Value', [], 'Tag', "cfg_" + key, 'ValueChangedFcn', @(src, ~) setNum(key, src.Value));
    h.Layout.Row = r; h.Layout.Column = c + 1;
    cfgFields.(key) = h;
end
BOOL = {'SNAIL_INVERT', 'snail reversed'; 'MINE_INVERT', 'drill reversed'; 'RESET_TOGETHER', 'reset both at once'};
bg = uigridlayout(sgr, [1 3], 'ColumnWidth', {'1x', '1x', '1.2x'}, 'Padding', [0 0 0 0], 'ColumnSpacing', 6);
bg.Layout.Row = 5; bg.Layout.Column = [1 4];
for i = 1:size(BOOL, 1)
    key = BOOL{i, 1};
    h = uicheckbox(bg, 'Text', BOOL{i, 2}, 'Tag', "cfg_" + key, ...
        'ValueChangedFcn', @(src, ~) send(sprintf('SET %s %d', key, src.Value)));
    cfgFields.(key) = h;
end
% claw sweep, one row per angle: the claw moves to the angle whenever it is sent (nudge, set, or Enter),
% so it can be lined up by eye on the crab. Set always sends, even when the number did not change.
CLAW = {'CLAW_REST', 'claw up deg'; 'CLAW_STRIKE', 'claw strike deg'};
NUDGE = [-5 -1 1 5];
for i = 1:size(CLAW, 1)
    key = CLAW{i, 1};
    cg = uigridlayout(sgr, [1 7], 'ColumnWidth', {'1.5x', '1x', 34, 34, 34, 34, '1x'}, ...
        'Padding', [0 0 0 0], 'ColumnSpacing', 4);
    cg.Layout.Row = 5 + i; cg.Layout.Column = [1 4];
    uilabel(cg, 'Text', CLAW{i, 2});
    h = uieditfield(cg, 'numeric', 'Limits', [0 180], 'ValueDisplayFormat', '%.0f', 'AllowEmpty', 'on', ...
        'Value', [], 'Tag', "cfg_" + key, 'ValueChangedFcn', @(src, ~) setClaw(key, src.Value));
    cfgFields.(key) = h;
    for nd = NUDGE
        uibutton(cg, 'Text', sprintf('%+d', nd), 'Tag', sprintf('claw_%s_%+d', key, nd), ...
            'ButtonPushedFcn', @(~, ~) nudgeClaw(key, nd));
    end
    uibutton(cg, 'Text', 'set', 'Tag', "clawSet_" + key, 'ButtonPushedFcn', @(~, ~) setClaw(key, h.Value));
end
lb = uilabel(sgr, 'Text', 'steps/mm check', 'FontWeight', 'bold'); lb.Layout.Row = 8; lb.Layout.Column = 1;
testBeltDrop = uidropdown(sgr, 'Items', cellstr(lower(LABEL)), 'Value', 'snail');
testBeltDrop.Layout.Row = 8; testBeltDrop.Layout.Column = 2;
lb = uilabel(sgr, 'Text', 'test mm'); lb.Layout.Row = 8; lb.Layout.Column = 3;
testDistField = uieditfield(sgr, 'numeric', 'Value', 300, 'Limits', [10 600]);
testDistField.Layout.Row = 8; testDistField.Layout.Column = 4;
tb = uibutton(sgr, 'Text', 'run test move', 'Tag', 'testBtn', 'ButtonPushedFcn', @(~, ~) runTest());
tb.Layout.Row = 9; tb.Layout.Column = [1 2];
lb = uilabel(sgr, 'Text', 'measured mm'); lb.Layout.Row = 9; lb.Layout.Column = 3;
measField = uieditfield(sgr, 'numeric', 'Value', 0, 'Limits', [0 700], 'Tag', 'measField', ...
    'ValueChangedFcn', @(~, ~) computeSpm());
measField.Layout.Row = 9; measField.Layout.Column = 4;
spmLbl = uilabel(sgr, 'Text', 'Tape the carriage edge, run, measure.');
spmLbl.Layout.Row = 10; spmLbl.Layout.Column = [1 3];
ab = uibutton(sgr, 'Text', 'apply', 'Tag', 'applySpmBtn', 'ButtonPushedFcn', @(~, ~) applySpm());
ab.Layout.Row = 10; ab.Layout.Column = 4;

% row 5: game commands, one full width strip in game order (left to right, then the second row)
gp = uipanel(g, 'Title', 'game commands (each one is timed)');
gg = uigridlayout(gp, [2 6], 'RowHeight', {28, 28}, 'ColumnWidth', repmat({'1x'}, 1, 6), ...
    'Padding', [6 6 6 6], 'RowSpacing', 6, 'ColumnSpacing', 6);
for i = 1:numel(GAME)
    cmd = GAME(i);
    uibutton(gg, 'Text', lower(cmd), 'Tag', "game_" + cmd, 'ButtonPushedFcn', @(~, ~) runGame(cmd));
end
wholeBtn = uibutton(gg, 'Text', 'run whole game', 'Tag', 'wholeGameBtn', 'FontWeight', 'bold', ...
    'ButtonPushedFcn', @(~, ~) runWholeGame());
% arcade buttons: one lamp each, green while it is held down (the Pico reports BTN <name> 1, then 0)
bl = uigridlayout(gg, [1 6], 'ColumnWidth', {14, '1x', 14, '1x', 14, '1x'}, 'Padding', [4 0 0 0], ...
    'ColumnSpacing', 3);
btnLamp = gobjects(1, numel(BUTTON_NAMES));
for i = 1:numel(BUTTON_NAMES)
    btnLamp(i) = uilamp(bl, 'Color', W35, 'Tag', "btnLamp_" + BUTTON_NAMES(i), ...
        'Tooltip', sprintf('arcade button %s: green while pressed', lower(BUTTON_NAMES(i))));
    uilabel(bl, 'Text', lower(BUTTON_NAMES(i)));
end
uibutton(gg, 'Text', 'clear timing', 'ButtonPushedFcn', @(~, ~) clearTiming());

% row 6: timing, log
bot = uigridlayout(g, [1 2], 'ColumnWidth', {560, '1x'}, 'Padding', [0 0 0 0]);
tp = uipanel(bot, 'Title', 'timing, newest on top (total = until done, belt = moving)');
tgl = uigridlayout(tp, [1 1], 'Padding', [6 6 6 6]);
timingTbl = uitable(tgl, 'ColumnName', {'time', 'command', 'total s', 'belt s', 'result'}, 'RowName', {}, ...
    'ColumnWidth', {85, 175, 75, 70, 'auto'}, 'Tag', 'timingTbl', 'Data', timing);
addStyle(timingTbl, uistyle('HorizontalAlignment', 'right'), 'column', [3 4]);

lp = uipanel(bot, 'Title', 'serial log, newest on top (pos lines not shown)');
lgl = uigridlayout(lp, [1 1], 'Padding', [6 6 6 6]);
logArea = uitextarea(lgl, 'Editable', 'off', 'Value', {''}, 'Tag', 'logArea');

styleAll();
stopBtn.BackgroundColor = WHITE;            % inverted: the one control that has to be found at a glance
stopBtn.FontColor = BLACK;
wholeBtn.FontColor = GREEN;
statusLbl.FontColor = GREEN;
for k = 1:2
    posBig(k).FontColor = GREEN;
end

setappdata(fig, 'api', struct('send', @send, 'restart', @restartPico, 'upload', @uploadBench, 'state', @state));
refreshStops();
drawLimits();
drawPos();
refreshPorts();
if strlength(string(opt.Port)) > 0
    allPorts = serialportlist("all");
    fillPorts(allPorts, findPico(allPorts), string(opt.Port));
end
if opt.AutoConnect
    startLink();
end
if nargout > 0
    out = fig;          % never clear fig itself: every callback below uses it after this returns
end

% =====================================================================
% connection
% =====================================================================
    function refreshPorts()
        % lists every port; selects the Pico if it is plugged in, otherwise leaves the box empty so
        % the link keeps looking for it
        ports = serialportlist("all");
        keep = portValue();
        picos = findPico(ports);
        if ~opt.Usb
            picos = strings(0, 1);
        end
        if isTcp(keep)
            fillPorts(ports, picos, keep);
        elseif ~isempty(picos)
            fillPorts(ports, picos, picos(1));
        else
            fillPorts(ports, picos, "");
        end
    end

    function fillPorts(ports, picos, sel)
        % the port box: every serial port, each with a note saying what it is, wired Picos first; sel (a
        % bare port, or "") is selected
        list = strings(0, 1);
        if sel ~= ""
            list(end + 1, 1) = sel;
        end
        list = unique([ports(:); list], 'stable');
        dup = startsWith(list, "/dev/tty.") & ismember("/dev/cu." + extractAfter(list, "/dev/tty."), list);
        list = list(~dup);                  % macOS lists each port twice; MATLAB uses the cu. one
        rank = zeros(size(list));
        labels = strings(size(list));
        for q = 1:numel(list)
            [labels(q), rank(q)] = portLabel(list(q), picos);
        end
        [~, order] = sort(rank);
        portDrop.Items = cellstr([""; labels(order)]);
        if sel == ""
            portDrop.Value = '';
        else
            portDrop.Value = char(portLabel(sel, picos));
        end
    end

    function [s, rank] = portLabel(port, picos)
        % "port  (note)": (wired) a Pico on USB, (simulator) sim/ on this computer, (other device) any
        % other serial port
        port = string(port);
        if isRemote(port)
            s = port + "  (wifi)"; rank = 2;
        elseif isTcp(port)
            s = port + "  (simulator)"; rank = 3;
        elseif ismember(port, picos)
            s = port + "  (wired)"; rank = 1;
        else
            s = port + "  (other device)"; rank = 4;
        end
    end

    function port = portValue()
        % the port in the box without its note (typed ports have no note)
        v = string(portDrop.Value);
        port = strtrim(extractBefore(v + "  (", "  ("));
    end

    function picos = findPico(ports)
        % ports that belong to a Raspberry Pi Pico (USB vendor 0x2E8A = 11914); if the Mac can't say,
        % any usbmodem port; on Windows the only COM port if there is just one
        picos = strings(0, 1);
        if ismac
            [st, out] = system('ioreg -r -c IOUSBHostDevice -l -w0');
            if st == 0
                for blk = split(string(out), newline + "+-o ").'
                    v = regexp(blk, '"idVendor" = (\d+)', 'tokens', 'once');   % the device's own, first
                    if ~isempty(v) && str2double(v{1}) == 11914
                        cu = regexp(blk, '"IOCalloutDevice" = "([^"]+)"', 'tokens');
                        picos = [picos; string(cellfun(@(x) x{1}, cu, 'UniformOutput', false)).']; %#ok<AGROW>
                    end
                end
            end
            picos = picos(ismember(picos, ports));
            if isempty(picos)
                picos = ports(contains(ports, "cu.usbmodem"));
            end
        elseif isscalar(ports)
            picos = ports;
        else
            picos = ports(contains(ports, "ttyACM"));
        end
    end

    function tf = isTcp(port)
        % tcp:HOST:PORT talks to the simulated Pico in sim/ (testing this window without hardware)
        tf = startsWith(string(port), "tcp:");
    end

    function tf = isRemote(port)
        % the real Pico over WiFi (a TCP port that isn't the simulator on this computer)
        tf = isTcp(port) && ~startsWith(extractAfter(string(port), 4), ["127.0.0.1" "localhost"]);
    end

    function toggleConnect()
        if wantLink
            giveToVSCode();
        else
            startLink();
        end
    end

    function startLink()
        wantLink = true;
        waitNote = "";
        asked = false;
        freeAsked = "";
        connectBtn.Text = 'give to vs code';
        if isempty(linkTimer) || ~isvalid(linkTimer)
            linkTimer = timer('ExecutionMode', 'fixedSpacing', 'Period', 1, 'BusyMode', 'drop', ...
                'Name', 'belt_bench link', 'Tag', TIMER_TAG, 'TimerFcn', @(~, ~) linkTick());
        end
        linkTick();
        if isvalid(linkTimer) && strcmp(linkTimer.Running, 'off')
            start(linkTimer);
        end
    end

    function linkTick()
        % once a second: if connected, check the Pico is still there; if not, find it and connect
        if closing || ~isvalid(fig) || ~wantLink
            return;
        end
        try
            if ~isempty(p)
                if ~isTcp(linkPort) && ~ismember(linkPort, serialportlist("all"))
                    closePort();
                    logLine("The Pico went away (reset or unplugged). Reconnecting when it is back.");
                    statusLbl.Text = 'Waiting for the Pico to come back';
                end
                return;
            end
            port = pickPort();
            if port == ""
                waiting("Waiting for the Pico (plug it in)");
                return;
            end
            if ~isTcp(port) && ~ispc
                freeStale(port);
                [holder, pid] = portHolder(port);
                if holder == "vscode"
                    askRelease(port);
                    return;
                elseif startsWith(holder, "MATLAB")
                    offerQuit(port, pid);
                    return;
                elseif holder ~= ""
                    waiting(sprintf("%s is open in %s (pid %d). Close it there.", port, holder, pid));
                    return;
                end
            end
            openLink(port);
        catch ME
            waiting("Connecting failed: " + ME.message);
        end
    end

    function port = pickPort()
        % the port in the box if it is plugged in, otherwise the Pico wherever it shows up
        port = portValue();
        if isTcp(port)
            return;
        end
        ports = serialportlist("all");
        if port ~= "" && ismember(port, ports) && opt.Usb
            return;
        end
        picos = findPico(ports);
        if ~opt.Usb
            picos = strings(0, 1);
        end
        if ~isempty(picos)
            port = picos(1);
            fillPorts(ports, picos, port);
            return;
        end
        port = "";
    end

    function [holder, pid, mine] = portHolder(port)
        % who else has the port open: "" (nobody), "vscode" (MicroPico), or the program's name. On a Mac
        % MicroPico opens /dev/tty.usbmodemX while MATLAB uses /dev/cu.usbmodemX, so check both names.
        % mine: this MATLAB has it open itself.
        holder = ""; pid = 0; mine = false;
        tok = regexp(char(port), '^/dev/(cu|tty)\.(.+)$', 'tokens', 'once');
        if isempty(tok)
            files = string(port);
        else
            files = "/dev/cu." + tok{2} + " /dev/tty." + tok{2};
        end
        [~, out] = system("lsof -t " + files + " 2>/dev/null");
        pids = sscanf(out, '%d');
        mine = any(ismember(pids, ownMatlabPids()));
        pids(ismember(pids, ownMatlabPids())) = [];
        if isempty(pids)
            return;
        end
        pid = pids(1);
        [~, comm] = system(sprintf('ps -o comm= -p %d', pid));
        comm = strtrim(string(comm));
        if contains(comm, ["Visual Studio Code" "Code Helper" "Cursor" "VSCodium"])
            holder = "vscode";
        else
            [~, holder] = fileparts(comm);
            holder = string(holder);
        end
    end

    function freeStale(port)
        % serial connections to this port still open in this MATLAB while this window isn't connected
        % block it (belt_bench locks the port, so not even this MATLAB can open it a second time). One an
        % earlier belt_bench window left behind (an error or a VS Code restart kept it from closing) is
        % closed right away; any other (the game program, one made in the Command Window) only if you agree.
        if ~isempty(p) || ~exist('serialportfind', 'file')
            return;
        end
        try
            staleList = serialportfind("Port", port);
        catch
            return;
        end
        if isempty(staleList)
            return;
        end
        staleMine = false(1, numel(staleList));
        for si = 1:numel(staleList)
            staleMine(si) = string(staleList(si).Tag) == "belt_bench";
        end
        if any(staleMine)
            delete(staleList(staleMine));
            logLine("Closed a connection to " + port + " that an earlier belt_bench window left open.");
        end
        if ~all(staleMine)
            waiting(port + " is open in another serial connection in this MATLAB (the game program, or one " + ...
                "made in the Command Window).");
            if freeAsked ~= "this:" + port
                freeAsked = "this:" + port;
                askFix(port + " is open in another serial connection in this MATLAB (the game program, or " + ...
                    "one made in the Command Window), so belt_bench can't open it. Close that connection?", ...
                    "Close it", @() closeOthers(port));
            end
        end
    end

    function closeOthers(port)
        if isempty(p)
            try
                delete(serialportfind("Port", port));
                logLine("Closed the other connection to " + port + ".");
            catch ME
                logLine("Couldn't close it: " + ME.message);
            end
        end
    end

    function offerQuit(port, pid)
        % another MATLAB has the port: usually one that VS Code restarted and left running
        [~, heldSince] = system(sprintf('ps -o lstart= -p %d', pid));
        heldSince = strtrim(string(heldSince));
        waiting(sprintf("%s is open in another MATLAB (pid %d, running since %s).", port, pid, heldSince));
        if freeAsked == "pid:" + pid || ismember(pid, ownMatlabPids())
            return;
        end
        freeAsked = "pid:" + pid;
        askFix(sprintf(['%s is open in another MATLAB (pid %d, running since %s), so belt_bench can''t ' ...
            'open it. Usually that is a MATLAB that VS Code restarted and left behind. Quit that MATLAB to ' ...
            'free the port? Anything unsaved in it is lost.'], port, pid, heldSince), ...
            "Quit that MATLAB", @() quitMatlab(pid));
    end

    function quitMatlab(pid)
        % the MATLAB holding the port, plus the MATLAB that started it (the same session), never this one
        victims = pid;
        [~, psTxt] = system(sprintf('ps -o ppid=,comm= -p %d', pid));
        pj = regexp(strtrim(psTxt), '^(\d+)\s+(.*)$', 'tokens', 'once');
        if ~isempty(pj) && contains(pj{2}, "MATLAB")
            victims(end + 1) = str2double(pj{1});
        end
        victims = setdiff(victims, ownMatlabPids());
        if isempty(victims)
            return;
        end
        quitList = strjoin(string(victims), " ");
        logLine("Quitting the other MATLAB (pid " + quitList + ") to free the port.");
        system("kill -TERM " + quitList + " 2>/dev/null");
        for vi = 1:30                       % up to 3 s to quit by itself
            if all(arrayfun(@(v) system(sprintf('kill -0 %d 2>/dev/null', v)), victims) ~= 0)
                break;
            end
            pause(0.1);
        end
        system("kill -KILL " + quitList + " 2>/dev/null");
        freeAsked = "";
    end

    function askFix(msg, yesText, onYes)
        % one question at a time; the link timer keeps trying meanwhile and connects once the port is free
        if fixOpen
            return;
        end
        fixOpen = true;
        fixAction = onYes;
        try
            uiconfirm(fig, msg, 'belt_bench', 'Options', {char(yesText), 'Leave it'}, 'DefaultOption', 1, ...
                'CancelOption', 2, 'CloseFcn', @(~, e) fixAnswered(e, char(yesText)));
        catch
            fixOpen = false;                % no dialog (hidden window): the status line says what's wrong
        end
    end

    function fixAnswered(e, yesText)
        fixOpen = false;
        if strcmp(e.SelectedOption, yesText) && ~isempty(fixAction)
            fixAction();
        end
        fixAction = [];
    end

    function pids = ownMatlabPids()
        % this MATLAB's processes: it can run as two (the one VS Code starts and the one running code), so
        % matlabProcessID plus every MATLAB process above or below it
        if ~isempty(myPids)
            pids = myPids;
            return;
        end
        selfPid = matlabProcessID;
        pids = selfPid;
        [st, psTxt] = system('ps -axo pid=,ppid=,comm=');
        if st ~= 0
            return;
        end
        psLines = strtrim(splitlines(string(psTxt)));
        psPid = zeros(numel(psLines), 1); psPpid = psPid; psMl = false(numel(psLines), 1);
        for pj = 1:numel(psLines)
            tk = regexp(psLines(pj), '^(\d+)\s+(\d+)\s+(.*)$', 'tokens', 'once');
            if ~isempty(tk)
                psPid(pj) = str2double(tk(1)); psPpid(pj) = str2double(tk(2));
                psMl(pj) = contains(tk(3), "MATLAB");
            end
        end
        famPids = selfPid;
        famUp = selfPid;
        while true                          % up: the processes that started this one
            pj = find(psPid == famUp, 1);
            if isempty(pj) || psPpid(pj) <= 1
                break;
            end
            famUp = psPpid(pj);
            famPids(end + 1) = famUp; %#ok<AGROW>
        end
        famTodo = selfPid;
        while ~isempty(famTodo)             % down: the ones this one started
            famKids = psPid(psPpid == famTodo(1) & psPid > 0).';
            famTodo = [famTodo(2:end) famKids];
            famPids = [famPids famKids]; %#ok<AGROW>
        end
        pids = unique([selfPid; psPid(ismember(psPid, famPids) & psMl)]).';
        myPids = pids;
    end

    function askRelease(port)
        % ask the Pico handoff extension to run MicroPico > Disconnect; ask again every 8 s
        if asked && toc(askedAt) < 8
            return;
        end
        if ~asked
            logLine("MicroPico in VS Code has " + port + ". Asking it to disconnect.");
            statusLbl.Text = 'Asking MicroPico to let go of the port...';
        elseif handoffRunning()
            waiting("MicroPico hasn't let go of " + port + ". Click ""Pico Connected"" in the VS Code status bar.");
        else
            waiting("MicroPico in VS Code has " + port + " and the Pico handoff extension isn't running. " + ...
                "Click ""Pico Connected"" in the VS Code status bar, or run bench/pico-handoff/install.sh once.");
        end
        writeRequest("release", port);
        asked = true;
        askedAt = tic;
    end

    function giveToVSCode()
        wantLink = false;
        connectBtn.Text = 'connect';
        port = linkPort;
        if isempty(p)
            statusLbl.Text = 'Not connected';
            logLine("Stopped connecting");
            return;
        end
        stopBelts();
        closePort();
        statusLbl.Text = 'Not connected (port given to VS Code)';
        if isTcp(port)
            logLine("Disconnected");
        else
            writeRequest("connect", port);
            logLine("Gave " + port + " to VS Code. MicroPico connects and stops the Pico program; " + ...
                "connect here takes the port back and restarts it.");
        end
    end

    function openLink(port)
        try
            if isTcp(port)
                hp = split(extractAfter(port, 4), ":");
                p = tcpclient(hp(1), str2double(hp(2)), 'Timeout', 2, 'ConnectTimeout', 3);
            else
                p = serialport(port, 115200, 'Timeout', 2);
                p.Tag = "belt_bench";       % so a later window can tell a connection this one left open
            end
        catch ME
            p = [];
            waiting("Couldn't open " + port + ": " + ME.message);
            if ispc
                askRelease(port);           % no lsof on Windows: MicroPico is the usual reason
            elseif ~isTcp(port)
                [~, ~, mine] = portHolder(port);
                if mine
                    waiting("This MATLAB still has " + port + " open from an earlier connection that " + ...
                        "nothing here can close. Restart MATLAB (VS Code: MATLAB: Restart MATLAB), " + ...
                        "then run belt_bench again.");
                end
            end
            return;
        end
        linkPort = port;
        linkGen = linkGen + 1;
        if ismac && ~isTcp(port)
            lockPort(port);
        end
        configureTerminator(p, "LF");
        flush(p);
        rx = '';
        configureCallback(p, "terminator", @(src, ~) onSerial(src));
        connectBtn.Text = 'give to vs code';
        statusLbl.Text = "Connected to " + port;
        logLine("Connected to " + port);
        waitNote = ""; asked = false;
        busy = false; current = ""; queue = strings(0, 1); programUp = false; autoRestarted = false;
        picoProgram = "unknown"; offeredUpload = false;
        send("GET");
        send("POS");
        later(1.5, @checkAlive);
    end

    function lockPort(port)
        % MATLAB opens the port shared, so MicroPico (when a VS Code window starts or reconnects)
        % could open it too and stop the Pico program. Set the port's exclusive flag (TIOCEXCL); it
        % stays until MATLAB closes the port, and everyone else gets "busy" until then.
        [st, out] = system(sprintf(['perl -MFcntl -e ''sysopen(my $f, $ARGV[0], O_RDWR|O_NOCTTY|O_NONBLOCK) ' ...
            'or die "$!\\n"; ioctl($f, 0x2000740d, 0) or die "$!\\n"'' %s 2>&1'], port));
        if st ~= 0
            logLine("Couldn't lock " + port + " (" + strtrim(string(out)) + "). MicroPico could still open it.");
        end
    end

    function checkAlive()
        % no CFG reply: the program isn't running (MicroPico stops it when it connects), so restart it
        % once; still nothing after that means the bench build isn't on the Pico
        if isempty(p) || programUp
            return;
        end
        if isRemote(linkPort)
            statusLbl.Text = 'Connected over WiFi but the Pico program does not answer';
            return;
        end
        if ~autoRestarted
            autoRestarted = true;
            logLine("No program answered (MicroPico stops it when it connects). Restarting it.");
            restartPico();
            later(5, @checkAlive);
        else
            busy = false; current = ""; queue = strings(0, 1);
            statusLbl.Text = 'No answer from the Pico program';
            logLine("Still no answer after a restart. Click upload bench build to put bench/main.py on the Pico.");
        end
    end

    function later(sec, fn)
        % run fn once after sec seconds, unless the window closed or the connection changed by then
        gen = linkGen;
        t = timer('StartDelay', sec, 'Tag', TIMER_TAG, 'StopFcn', @(src, ~) delete(src), ...
            'TimerFcn', @(~, ~) runIfSame(gen, fn));
        start(t);
    end

    function runIfSame(gen, fn)
        if ~closing && isvalid(fig) && gen == linkGen
            fn();
        end
    end

    function waiting(msg)
        % status line every time, log only when the message changes
        msg = string(msg);
        statusLbl.Text = msg;
        if msg ~= waitNote
            logLine(msg);
            waitNote = msg;
        end
    end

    function closePort()
        if ~isempty(p)
            try
                configureCallback(p, "off");
            catch
            end
            try
                delete(p);
            catch
            end
        end
        p = [];
        busy = false; current = ""; queue = strings(0, 1); tgt = [NaN NaN];
        drawPos();
    end

    function stopBelts()
        % "!" stops a move on the Pico; when nothing is moving the Pico ignores it
        if isempty(p)
            return;
        end
        try
            writeline(p, "!");
            pause(0.05);                    % let it go out before the port closes
        catch
        end
    end

    function writeRequest(action, port)
        % for the Pico handoff extension in VS Code (see pico-handoff/extension.js)
        folder = handoffDir();
        if ~isfolder(folder)
            mkdir(folder);
        end
        ms = round(posixtime(datetime('now', 'TimeZone', 'UTC')) * 1000);
        reqCount = reqCount + 1;
        r = struct('id', sprintf('%d-%d-%d', matlabProcessID, ms, reqCount), 'time', int64(ms), ...
            'action', char(action), 'port', char(port), 'from', 'belt_bench');
        tmp = fullfile(folder, 'request.tmp');
        writeText(tmp, jsonencode(r));
        movefile(tmp, fullfile(folder, 'request.json'), 'f');   % whole file at once: never read half written
    end

    function d = handoffDir()
        home = getenv('HOME');
        if ispc
            home = getenv('USERPROFILE');
        end
        d = fullfile(home, '.pico-handoff');
    end

    function tf = handoffRunning()
        % each VS Code window running the extension leaves hosts/<pid>.json
        tf = false;
        for hf = dir(fullfile(handoffDir(), 'hosts', '*.json')).'
            pid = sscanf(hf.name, '%d');
            if ~isempty(pid) && (ispc || system(sprintf('kill -0 %d 2>/dev/null', pid)) == 0)
                tf = true;
                return;
            end
        end
    end

    function confirmRestart()
        if isempty(p)
            logLine("Not connected");
            return;
        end
        uiconfirm(fig, ['Restarting the Pico program re-zeros both belts where the carriages are now. ' ...
            'Put the snail at spawn and the drill parked first (or zero them again after).'], ...
            'restart pico program', 'Options', {'restart', 'cancel'}, 'DefaultOption', 2, ...
            'CloseFcn', @(~, e) restartIf(e.SelectedOption));
    end

    function restartIf(choice)
        if strcmp(choice, 'restart')
            restartPico();
        end
    end

    function restartPico()
        if isempty(p)
            return;
        end
        if isRemote(linkPort)
            logLine("Restarting needs the USB cable (or switch the Pico's power off and on).");
            return;
        end
        queue = strings(0, 1); busy = false; current = ""; programUp = false; picoProgram = "unknown";
        % Ctrl-C stops main.py. MicroPython empties its USB input when Ctrl-C interrupts a program, so
        % the rest goes after a pause: Ctrl-C clears the REPL line, Ctrl-B leaves raw REPL if MicroPico
        % left it there, Ctrl-D soft resets, which runs main.py again
        try
            write(p, uint8(3), "uint8");
            pause(0.4);
            write(p, uint8([3 2 4]), "uint8");
        catch ME
            logLine("Restart failed: " + ME.message);
            return;
        end
        pos = [0 0]; tgt = [NaN NaN];
        drawPos();
        logLine("> restart (Ctrl-C, Ctrl-C, Ctrl-B, Ctrl-D)");
        statusLbl.Text = 'Restarting the Pico program...';
    end

% =====================================================================
% sending and receiving
% =====================================================================
    function send(cmd)
        if isempty(p)
            logLine("Not connected: " + cmd);
            return;
        end
        if uploading
            statusLbl.Text = 'Uploading the bench build, wait for it to finish';
            return;
        end
        cmd = upper(strtrim(string(cmd)));
        op = extractBefore(cmd + " ", " ");
        if picoProgram == "game" && ismember(op, BENCH_OPS)
            statusLbl.Text = "The game program has no " + op + ": click upload bench build";
            return;
        end
        queue(end + 1) = cmd;
        sendNext();
    end

    function sendIdle(cmd)
        % jogs and moves: skipped while something is running instead of piling up
        if busy
            statusLbl.Text = sprintf('Busy with %s (STOP or wait)', current);
            return;
        end
        send(cmd);
    end

    function sendNext()
        if busy || isempty(queue) || isempty(p)
            return;
        end
        current = queue(1);
        queue(1) = [];
        busy = true; t0 = tic; moveSec = 0; errText = "";
        try
            writeline(p, current);
        catch ME
            closePort();
            logLine("Lost the link to the Pico (" + ME.message + "). Reconnecting.");
            return;
        end
        logLine("> " + current);
        statusLbl.Text = current + " ...";
    end

    function stopNow()
        queue = strings(0, 1);
        if ~isempty(p)
            writeline(p, "!");
            logLine("> ! (stop)");
        end
    end

    function onSerial(src)
        try
            n = src.NumBytesAvailable;
            if n == 0
                return;
            end
            rx = [rx, read(src, n, "char")];
            nl = find(rx == newline, 1);
            while ~isempty(nl)
                line = strtrim(rx(1:nl - 1));
                rx = rx(nl + 1:end);
                if ~isempty(line)
                    handleLine(string(line));
                end
                nl = find(rx == newline, 1);
            end
        catch ME
            logLine("Serial read error: " + ME.message);
        end
    end

    function handleLine(line)
        if startsWith(line, "POS ")
            v = sscanf(extractAfter(line, 4), '%f');
            if numel(v) >= 2
                pos = v(1:2).';
                drawPos();
            end
            if busy
                statusLbl.Text = sprintf('%s ... %.1f s', current, toc(t0));
            end
            return;                         % ten a second while moving: not logged
        end
        if startsWith(line, "BTN ")
            parts = split(line);
            kb = find(BUTTON_NAMES == parts(2), 1);
            if numel(parts) >= 3 && ~isempty(kb)
                if parts(3) == "1"
                    btnLamp(kb).Color = GREEN;
                else
                    btnLamp(kb).Color = W35;
                    return;                 % let go: lamp only, not logged
                end
            end
            logLine("< " + line);
            return;
        end
        logLine("< " + line);
        if startsWith(line, "TGT ")
            parts = split(extractAfter(line, 4));
            kb = find(BELT == parts(1), 1);
            if ~isempty(kb)
                tgt(kb) = str2double(parts(2));
                drawPos();
            end
        elseif startsWith(line, "MOVE ")
            moveSec = moveSec + sscanf(extractAfter(line, 5), '%f', 1);
        elseif startsWith(line, "CFG ")
            programUp = true;
            picoProgram = "bench";
            parseCfg(extractAfter(line, 4));
        elseif startsWith(line, "STOPS ")
            parseStops(extractAfter(line, 6));
        elseif startsWith(line, "ERR:")
            errText = extractAfter(line, 4);
            statusLbl.Text = "ERR: " + errText;
            if startsWith(errText, "unknown command GET")
                picoProgram = "game";
                queue = strings(0, 1);      % the POS behind it would only fail too
                logLine("The Pico is running the game main.py, which has no bench commands, so the belts " + ...
                    "won't jog. Click upload bench build.");
                offerUpload();
            end
            if picoProgram == "game"
                statusLbl.Text = 'Pico runs the game program: click upload bench build';
            elseif startsWith(errText, ["unknown command" "SET CLAW" "SET DRILL"]) && contains(errText, "unknown")
                statusLbl.Text = 'The bench build on the Pico is older than this window: click upload bench build';
                logLine(statusLbl.Text);
            end
        elseif startsWith(line, "READY")
            programUp = true;
            picoProgram = "unknown";        % a program just started; GET below says which
            busy = false; current = ""; queue = strings(0, 1);
            pos = [0 0]; tgt = [NaN NaN];
            set(btnLamp, 'Color', W35);
            drawPos();
            statusLbl.Text = 'Pico program started: both belts zeroed where they are';
            logLine("Pico program started. Both belts count from where they are now; if that isn't " + ...
                "spawn and parked, jog there and press zero here.");
            send("GET");
            send("POS");
        elseif startsWith(line, "DONE:")
            programUp = true;               % a program is running, whichever it is
            finishCommand(extractAfter(line, 5));
        end
    end

    function finishCommand(cmd)
        if ~busy || ~strcmpi(cmd, current)
            return;                         % a DONE for something this window did not send
        end
        dt = toc(t0);
        busy = false;
        op = extractBefore(current + " ", " ");
        if ismember(op, ["JOG" "GOTO"]) || ismember(current, GAME)
            if errText == ""
                res = "ok";
            else
                res = errText;
            end
            timing(end + 1, :) = {char(datetime('now', 'Format', 'HH:mm:ss')), char(current), ...
                round(dt, 2), round(moveSec, 2), char(res)};
            showTiming();
            dirty = true;
        end
        if errText ~= "" && ismember(op, ["SET" "STOP"])
            queue(end + 1) = "GET";         % put the screen back in step with the Pico
        elseif ismember(op, ["SET" "STOP"])
            dirty = true;
        end
        tgt = [NaN NaN];
        drawPos();
        if errText == ""
            statusLbl.Text = sprintf('%s done in %.2f s', current, dt);
        end
        current = "";
        sendNext();
    end

    function parseCfg(s)
        pairs = split(strtrim(s));
        for i2 = 1:numel(pairs)
            kv = split(pairs(i2), "=");
            if numel(kv) ~= 2
                continue;
            end
            key2 = char(kv(1));
            val = str2double(kv(2));
            cfg.(key2) = val;
            if isfield(cfgFields, key2) && ~any(startsWith(queue, "SET " + key2 + " "))
                h2 = cfgFields.(key2);
                try
                    if isa(h2, 'matlab.ui.control.CheckBox')
                        h2.Value = val ~= 0;
                    else
                        h2.Value = val;
                    end
                catch
                    logLine(sprintf('%s = %g is outside what this window allows', key2, val));
                end
            end
        end
    end

    function parseStops(s)
        parts = split(strtrim(s));
        for i2 = 2:numel(parts)
            kv = split(parts(i2), "=");
            if numel(kv) ~= 2
                continue;
            end
            if parts(1) == "SNAIL"
                j = find(SNAIL_NAMES == kv(1), 1);
                if ~isempty(j), snailStops(j) = str2double(kv(2)); end
            else
                j = find(MINE_NAMES == kv(1), 1);
                if ~isempty(j), mineStops(j) = str2double(kv(2)); end
            end
        end
        refreshStops();
    end

% =====================================================================
% moving
% =====================================================================
    function ok = okLimit(k2, target)
        lim = [limFields(k2, 1).Value limFields(k2, 2).Value];
        ok = ~limitsChk.Value || (target >= lim(1) - 1e-6 && target <= lim(2) + 1e-6);
        if ~ok
            logLine(sprintf(['Refused: %s to %.1f mm is outside the soft limits (%g to %g mm). ' ...
                'Change them or untick Soft limits on.'], LABEL(k2), target, lim));
        end
    end

    function jog(k2, d)
        if busy || isempty(p)
            if isempty(p), logLine("Not connected"); end
            return;
        end
        if okLimit(k2, pos(k2) + d)
            sendIdle(sprintf('JOG %s %.2f', BELT(k2), d));
        end
    end

    function gotoMm(k2, mm)
        if busy || isempty(p)
            if isempty(p), logLine("Not connected"); end
            return;
        end
        if okLimit(k2, mm)
            sendIdle(sprintf('GOTO %s %.2f', BELT(k2), mm));
        end
    end

    function clickTrack(k2, src)
        x = src.CurrentPoint(1, 1);
        gotoMm(k2, round(x * 5) / 5);       % nearest 0.2 mm (one full step)
    end

    function zeroBelt(k2)
        sendIdle("ZERO " + BELT(k2));
    end

    function runGame(cmd2)
        if isempty(p)
            logLine("Not connected");
            return;
        end
        sendIdle(cmd2);
    end

    function runWholeGame()
        if busy || isempty(p)
            if isempty(p), logLine("Not connected"); end
            return;
        end
        logLine("Running the whole game in order. STOP clears the rest.");
        for i2 = 1:numel(GAME)
            send(GAME(i2));
        end
    end

% =====================================================================
% stops
% =====================================================================
    function [k2, name] = rowInfo(row)
        if row <= numel(SNAIL_NAMES)
            k2 = 1; name = SNAIL_NAMES(row);
        else
            k2 = 2; name = MINE_NAMES(row - numel(SNAIL_NAMES));
        end
    end

    function row = selectedRow()
        row = stopTbl.Selection;
        if isempty(row)
            logLine("Select a stop in the table first.");
        else
            row = row(1);
        end
    end

    function goSelected()
        row = selectedRow();
        if isempty(row), return; end
        [k2, name] = rowInfo(row);
        if k2 == 1
            gotoMm(1, snailStops(SNAIL_NAMES == name));
        else
            gotoMm(2, mineStops(MINE_NAMES == name));
        end
    end

    function setHere()
        row = selectedRow();
        if isempty(row), return; end
        [k2, name] = rowInfo(row);
        if busy
            logLine("Wait for the move to finish first.");
        elseif ismember(name, ZERO_NAME)
            logLine(name + " is always 0. Jog there and use zero here instead.");
        else
            send(sprintf('STOP %s %.2f', upper(name), pos(k2)));
        end
    end

    function onStopEdit(src, e)
        row = e.Indices(1);
        [~, name] = rowInfo(row);
        v = e.NewData;
        if ~isnumeric(v)
            v = str2double(v);
        end
        if ismember(name, ZERO_NAME) || ~isscalar(v) || ~isfinite(v)
            src.Data{row, 3} = e.PreviousData;
            logLine(name + " can't be set that way. Spawn and parked are always 0: jog there and use zero here.");
            return;
        end
        send(sprintf('STOP %s %.2f', upper(name), v));
    end

    function refreshStops()
        sel = stopTbl.Selection;
        d = cell(numel(SNAIL_NAMES) + numel(MINE_NAMES), 4);
        for j = 1:numel(SNAIL_NAMES)
            d(j, :) = {'snail', char(SNAIL_NAMES(j)), sprintf('%g', snailStops(j)), SNAIL_DEFAULT(j)};
        end
        for j = 1:numel(MINE_NAMES)
            d(numel(SNAIL_NAMES) + j, :) = {'drill', char(MINE_NAMES(j)), sprintf('%g', mineStops(j)), MINE_DEFAULT(j)};
        end
        stopTbl.Data = d;
        if ~isempty(sel)
            stopTbl.Selection = sel;
        end
        drawStops();
    end

% =====================================================================
% drawing
% =====================================================================
    function drawStops()
        vals = {snailStops, mineStops};
        names = {SNAIL_NAMES, MINE_NAMES};
        for k2 = 1:2
            delete(stopMarks{k2});
            h2 = gobjects(0);
            for j = 1:numel(vals{k2})
                x = vals{k2}(j);
                h2(end + 1) = plot(ax(k2), [x x], [0.22 0.98], ':', 'Color', W55, 'LineWidth', 1.2, ...
                    'HitTest', 'off'); %#ok<AGROW>
                h2(end + 1) = text(ax(k2), x, 0.13, sprintf('%s %g', names{k2}(j), x), ...
                    'HorizontalAlignment', 'center', 'FontSize', 9, 'Color', W75, 'FontName', MONO, 'HitTest', 'off'); %#ok<AGROW>
            end
            stopMarks{k2} = h2;
            uistack(car(k2), 'top');
        end
    end

    function drawLimits()
        for k2 = 1:2
            delete(limMarks{k2});
            h2 = gobjects(0);
            for e2 = 1:2
                x = limFields(k2, e2).Value;
                h2(end + 1) = plot(ax(k2), [x x], [0 1], '--', 'Color', W35, ...
                    'HitTest', 'off'); %#ok<AGROW>
            end
            limMarks{k2} = h2;
        end
    end

    function drawPos()
        for k2 = 1:2
            car(k2).XData = pos(k2);
            tgtMark(k2).XData = tgt(k2);
            posTxt(k2).Position(1) = pos(k2);
            posTxt(k2).String = sprintf('%.1f', pos(k2));
            posBig(k2).Text = sprintf('%s  %.2f mm', lower(LABEL(k2)), pos(k2));
            xl = ax(k2).XLim;
            if pos(k2) < xl(1) || pos(k2) > xl(2)
                ax(k2).XLim = [min(xl(1), pos(k2) - 20), max(xl(2), pos(k2) + 20)];
            end
        end
    end

    function logLine(s)
        % newest line on top, so the latest is always in view without scrolling
        if ~isvalid(logArea)
            return;                         % window already closing
        end
        v = logArea.Value;
        if isscalar(v) && isempty(v{1})
            v = {};
        end
        v = [{char(s)}; v(:)];
        if numel(v) > 600
            v = v(1:600);
        end
        logArea.Value = v;
    end

% =====================================================================
% uploading the bench build
% =====================================================================
    function offerUpload()
        if offeredUpload || uploading || strcmp(fig.Visible, 'off') || isRemote(linkPort)
            return;
        end
        offeredUpload = true;
        uiconfirm(fig, ['The Pico is running the game main.py, which has no bench commands, so the belts ' ...
            'won''t jog. Copy bench/main.py to the Pico as main.py now? Its current main.py is saved to ' ...
            'the calibration folder first, and the bench build answers the game commands the same way. ' ...
            'The restart after it zeros both belts where they are.'], 'upload bench build', ...
            'Options', {'upload', 'not now'}, 'DefaultOption', 1, 'CancelOption', 2, ...
            'CloseFcn', @(~, e) uploadIf(e.SelectedOption));
    end

    function confirmUpload()
        if isempty(p)
            logLine("Not connected");
            return;
        end
        uiconfirm(fig, ['Copy bench/main.py to the Pico as main.py and restart it? Its current main.py is ' ...
            'saved to the calibration folder first. The restart zeros both belts where they are.'], ...
            'upload bench build', 'Options', {'upload', 'cancel'}, 'DefaultOption', 1, 'CancelOption', 2, ...
            'CloseFcn', @(~, e) uploadIf(e.SelectedOption));
    end

    function uploadIf(choice)
        if strcmp(choice, 'upload')
            uploadBench();
        end
    end

    function uploadBench()
        % what MicroPico and mpremote do: stop the program, raw REPL, save the old main.py, write each file
        % in hex chunks to a temporary file, check its size, swap it in, restart. Copies main.py and link.py.
        if isempty(p) || uploading
            return;
        end
        if isRemote(linkPort)
            logLine("Uploading needs the USB cable: plug the Pico into this computer.");
            return;
        end
        here = fileparts(mfilename('fullpath'));
        files = ["main.py" "link.py"];
        if isfile(fullfile(here, 'index.html.gz'))
            files(end + 1) = "index.html.gz";   % the tablet game (survive_the_vent("build"))
        end
        uploading = true;
        linkGen = linkGen + 1;              % cancels the answer check still pending from connecting
        queue = strings(0, 1); busy = false; current = "";
        configureCallback(p, "off");
        logLine("Uploading the bench build: " + strjoin(files, ", ") + "...");
        statusLbl.Text = 'Uploading the bench build...';
        drawnow;
        ok = false;
        try
            rawEnter();
            rawExec("import ubinascii, os");
            for fname = files
                fid = fopen(fullfile(here, fname), 'r');
                data = fread(fid, Inf, '*uint8').';
                fclose(fid);
                oldBytes = readRemote(fname);
                if isequal(oldBytes, data)
                    logLine(fname + " on the Pico is already up to date.");
                    continue;
                end
                if fname == "main.py" && ~isempty(oldBytes)
                    folder = char(opt.SaveFolder);
                    if ~isfolder(folder)
                        mkdir(folder);
                    end
                    bak = fullfile(folder, ['pico_main_before_bench_' ...
                        char(datetime('now', 'Format', 'yyyy-MM-dd_HHmmss')) '.py']);
                    fid = fopen(bak, 'w');
                    fwrite(fid, oldBytes);
                    fclose(fid);
                    logLine(sprintf("Saved the Pico's old main.py (%d bytes) to %s", numel(oldBytes), bak));
                end
                writeRemote(fname, data);
                logLine(sprintf('Uploaded %s (%d bytes, size checked).', fname, numel(data)));
            end
            ok = true;
        catch ME
            logLine("Upload failed: " + ME.message + ". Only the files named above as uploaded were replaced.");
        end
        % leave raw REPL (Ctrl-B) and soft reset (Ctrl-D): main.py only runs after a reset from the
        % normal REPL. Whichever main.py is there now prints READY.
        try
            flush(p);
            rx = '';
            configureCallback(p, "terminator", @(src2, ~) onSerial(src2));
            write(p, uint8([2 4]), "uint8");
        catch
        end
        uploading = false;
        programUp = false; picoProgram = "unknown"; autoRestarted = ~ok;
        pos = [0 0]; tgt = [NaN NaN];
        drawPos();
        statusLbl.Text = 'Restarting the Pico program...';
        later(5, @checkAlive);
    end

    function oldBytes = readRemote(name)
        % a file's bytes from the Pico (empty if it isn't there), over the raw REPL
        old = rawExec(strjoin([
            "try:"
            "    f = open('" + name + "', 'rb')"
            "except OSError:"
            "    f = None"
            "while f:"
            "    b = f.read(512)"
            "    if not b:"
            "        break"
            "    print(ubinascii.hexlify(b).decode())"
            ], newline));
        hx = regexprep(old, '[^0-9a-fA-F]', '');
        oldBytes = uint8(sscanf(hx, '%2x')).';
    end

    function writeRemote(name, data)
        % write to a temporary file, check the size, then swap it in, so a broken upload never leaves
        % half a file
        rawExec("f = open('bench_upload.tmp', 'wb')");
        n = numel(data);
        for i0 = 1:1024:n
            chunk = data(i0:min(n, i0 + 1023));
            rawExec("f.write(ubinascii.unhexlify('" + string(reshape(dec2hex(double(chunk), 2).', 1, [])) + "'))");
            statusLbl.Text = sprintf('Uploading %s: %d%%', name, round(100 * min(n, i0 + 1023) / n));
            drawnow limitrate;
        end
        rawExec("f.close()");
        sz = str2double(strtrim(rawExec("print(os.stat('bench_upload.tmp')[6])")));
        if sz ~= n
            error('size check failed on %s: %g of %d bytes arrived', name, sz, n);
        end
        rawExec(strjoin([
            "try:"
            "    os.remove('" + name + "')"
            "except OSError:"
            "    pass"
            "os.rename('bench_upload.tmp', '" + name + "')"
            ], newline));
    end

    function rawEnter()
        % Ctrl-C stops the program (and MicroPython drops the rest of that USB packet, so pause), Ctrl-C
        % clears the REPL line, Ctrl-A enters raw REPL
        write(p, uint8(3), "uint8");
        pause(0.4);
        write(p, uint8([13 3 3]), "uint8");
        pause(0.1);
        flush(p);
        write(p, uint8([13 1]), "uint8");
        txt = '';
        t1 = tic;
        while ~contains(txt, ['raw REPL; CTRL-B to exit' char([13 10]) '>'])
            if toc(t1) > 3
                error('the Pico did not enter raw REPL (got "%s")', strtrim(txt(max(1, end - 80):end)));
            end
            txt = [txt, readSome()]; %#ok<AGROW>
        end
    end

    function out = rawExec(code)
        % raw REPL: send code, Ctrl-D runs it; the reply is OK, output, Ctrl-D, error text, Ctrl-D, >
        code = char(code);
        for k0 = 1:256:numel(code)
            write(p, uint8(code(k0:min(end, k0 + 255))), "uint8");
            pause(0.01);                    % 256 bytes at a time, as pyboard.py does
        end
        write(p, uint8(4), "uint8");
        txt = '';
        t1 = tic;
        while true
            e4 = find(txt == char(4));
            if numel(e4) >= 2 && any(txt(e4(2):end) == '>')
                break;
            end
            if toc(t1) > 5
                error('no reply from the raw REPL (got "%s")', strtrim(txt(max(1, end - 80):end)));
            end
            txt = [txt, readSome()]; %#ok<AGROW>
        end
        if ~startsWith(txt, 'OK')
            error('raw REPL refused the code (got "%s")', strtrim(txt(1:min(end, 80))));
        end
        out = txt(3:e4(1) - 1);
        err = strtrim(txt(e4(1) + 1:e4(2) - 1));
        if ~isempty(err)
            error('the Pico said: %s', err);
        end
    end

    function txt = readSome()
        n = p.NumBytesAvailable;
        if n > 0
            txt = char(read(p, n, "uint8"));
        else
            txt = '';
            pause(0.01);
        end
    end

% =====================================================================
% steps per mm check
% =====================================================================
    function runTest()
        if busy || isempty(p)
            if isempty(p), logLine("Not connected"); end
            return;
        end
        k2 = find(lower(LABEL) == string(testBeltDrop.Value), 1);
        d = testDistField.Value;
        if ~okLimit(k2, pos(k2) + d)
            return;
        end
        testBelt = k2; testDist = d; newSpm = NaN;
        testSpm = getCfg(BELT(k2) + "_SPM", 5);
        measField.Value = 0;
        spmLbl.Text = sprintf('Commanded %.1f mm. Measure the real travel and type it in.', d);
        sendIdle(sprintf('JOG %s %.2f', BELT(k2), d));
    end

    function computeSpm()
        if isnan(testDist)
            spmLbl.Text = 'Run a test move first.';
            return;
        end
        m = measField.Value;
        if m <= 0
            return;
        end
        newSpm = testSpm * testDist / m;
        spmLbl.Text = sprintf('%s: %.4f steps/mm (was %.4f, %+.2f%%)', LABEL(testBelt), newSpm, testSpm, ...
            100 * (newSpm / testSpm - 1));
    end

    function applySpm()
        if isnan(newSpm)
            spmLbl.Text = 'Run a test move and enter the measured travel first.';
            return;
        end
        send(sprintf('SET %s_SPM %.4f', BELT(testBelt), newSpm));
        logLine(sprintf('%s steps/mm set to %.4f. Positions now read in corrected mm (step counts are unchanged).', ...
            LABEL(testBelt), newSpm));
    end

    function setNum(key2, v)
        if isempty(v)                       % a field cleared by hand sends nothing
            return;
        end
        if isfield(cfg, 'SPEED') && ~isfield(cfg, key2)
            % the Pico answered GET without this setting: its bench build is older than this window
            statusLbl.Text = "The bench build on the Pico has no " + key2 + ": click upload bench build";
            logLine(statusLbl.Text);
            return;
        end
        send(sprintf('SET %s %g', key2, v));
    end

    function setClaw(key2, v)
        if isempty(v)
            statusLbl.Text = 'Type a claw angle first (0 to 180)';
            return;
        end
        cfgFields.(key2).Value = v;
        setNum(key2, v);
    end

    function nudgeClaw(key2, d)
        v = cfgFields.(key2).Value;
        if isempty(v)
            v = getCfg(key2, NaN);
        end
        if isnan(v)
            statusLbl.Text = 'No claw angle from the Pico yet: connect first';
            return;
        end
        setClaw(key2, min(180, max(0, v + d)));
    end

    function v = getCfg(key2, default)
        key2 = char(key2);
        if isfield(cfg, key2) && ~isnan(cfg.(key2))
            v = cfg.(key2);
        else
            v = default;
        end
    end

% =====================================================================
% saving
% =====================================================================
    function clearTiming()
        timing = cell(0, 5);
        showTiming();
    end

    function showTiming()
        % newest on top, seconds with two decimals (the saved files keep the numbers)
        d = flipud(timing);
        d(:, 3:4) = cellfun(@(x) sprintf('%.2f', x), d(:, 3:4), 'UniformOutput', false);
        timingTbl.Data = d;
    end

    function base = saveFiles()
        folder = char(opt.SaveFolder);
        if ~isfolder(folder)
            mkdir(folder);
        end
        now_ = datetime('now');
        stamp = char(datetime(now_, 'Format', 'yyyy-MM-dd_HHmmss'));
        base = fullfile(folder, ['belt_calibration_' stamp]);

        rec = struct();
        rec.saved = char(datetime(now_, 'Format', 'yyyy-MM-dd HH:mm:ss'));
        rec.note = 'Positions are counted steps from where each carriage was zeroed (snail at spawn, drill parked).';
        rec.settings = cfg;
        rec.snail_stops_mm = cell2struct(num2cell(snailStops), cellstr(SNAIL_NAMES), 2);
        rec.mine_stops_mm = cell2struct(num2cell(mineStops), cellstr(MINE_NAMES), 2);
        rec.soft_limits_mm = struct('snail', [limFields(1, 1).Value limFields(1, 2).Value], ...
            'drill', [limFields(2, 1).Value limFields(2, 2).Value]);
        if isempty(timing)
            rec.timing = [];
        else
            rec.timing = cell2struct(timing, {'time', 'command', 'total_s', 'belt_s', 'result'}, 2);
        end
        writeText([base '.json'], jsonencode(rec, 'PrettyPrint', true));
        saved = "_.json, _snippet.txt";
        if ~isempty(timing)
            writetable(cell2table(timing, 'VariableNames', {'time', 'command', 'total_s', 'belt_s', 'result'}), ...
                [base '_timing.csv']);
            saved = saved + ", _timing.csv";
        end

        lines = snippet(rec.saved);
        writeText([base '_snippet.txt'], strjoin(lines, newline));
        dirty = false;
        logLine("Saved " + string(base) + ": " + saved);
        for i2 = 1:numel(lines)
            logLine(lines(i2));
        end
    end

    function lines = snippet(when)
        tf = ["False" "True"];
        sp1 = getCfg('SNAIL_SPM', 5); sp2 = getCfg('MINE_SPM', 5);
        a1 = getCfg('SNAIL_AMPS', 0.7); a2 = getCfg('MINE_AMPS', 0.7);
        stopsTxt = strjoin(compose('"%s": %g', SNAIL_NAMES.', snailStops.'), ', ');
        lines = [
            "# belt_bench calibration, " + when
            "# Pico main.py: paste over the matching settings lines."
            "SNAIL_STOPS = {" + stopsTxt + "}"
            sprintf("MINE_OUT_MM = %g", mineStops(2))
            sprintf("STEPS_PER_MM = %.4g                # bench: snail %.4f, drill %.4f", sp1, sp1, sp2)
            sprintf("COIL_AMPS = %g                   # bench: snail %.2f A, drill %.2f A", max(a1, a2), a1, a2)
            sprintf("SNAIL_INVERT = %s", tf(1 + (getCfg('SNAIL_INVERT', 0) ~= 0)))
            sprintf("MINE_INVERT = %s", tf(1 + (getCfg('MINE_INVERT', 0) ~= 0)))
            sprintf("SPEED = %g", getCfg('SPEED', 15))
            sprintf("RETURN_SPEED = %g", getCfg('RETURN_SPEED', 20))
            sprintf("CREEP = %g", getCfg('CREEP', 3))
            sprintf("ACCEL = %g", getCfg('ACCEL', 60))
            sprintf("RESET_TOGETHER = %s", tf(1 + (getCfg('RESET_TOGETHER', 1) ~= 0)))
            sprintf("CLAW_REST   = %g              # claw up (degrees)", getCfg('CLAW_REST', 115))
            sprintf("CLAW_STRIKE = %g               # claw down on the shell (degrees)", getCfg('CLAW_STRIKE', 60))
            ];
        if abs(sp1 - sp2) > 1e-3 || abs(a1 - a2) > 1e-3
            lines(end + 1) = "# The belts ended up with different steps/mm or current. Korinna's main.py has one value";
            lines(end + 1) = "# for both, so either keep the bench build (it has one per belt) or split those settings.";
        end
        lines(end + 1) = "#";
        lines(end + 1) = "# MATLAB game program: longest time each command took on the bench (until DONE):";
        if isempty(timing)
            lines(end + 1) = "#   (no game commands timed yet)";
        else
            cmds = string(timing(:, 2));
            secs = cell2mat(timing(:, 3));
            worst = 0;
            for i2 = 1:numel(GAME)
                m = secs(cmds == GAME(i2));
                if ~isempty(m)
                    runs = "runs";
                    if isscalar(m), runs = "run"; end
                    lines(end + 1) = sprintf("#   %-18s %6.2f s (%d %s)", GAME(i2), max(m), numel(m), runs); %#ok<AGROW>
                    worst = max(worst, max(m));
                end
            end
            need = ceil(worst * 1.5 / 5) * 5;       % 50 percent margin, rounded up to 5 s
            if need > 10
                lines(end + 1) = sprintf("# serialport readline gives up after 10 s by default: set p.Timeout = %d;", need);
            elseif worst > 0
                lines(end + 1) = "# serialport's default 10 s Timeout covers every command timed so far.";
            end
        end
    end

    function writeText(file, txt)
        fid = fopen(file, 'w');
        if fid < 0
            logLine("Couldn't write " + string(file));
            return;
        end
        fprintf(fid, '%s\n', txt);
        fclose(fid);
    end

% =====================================================================
% keys, closing, scripting
% =====================================================================
    function onKey(e)
        % Cmd+Q / Cmd+W (Ctrl on Windows) quit from anywhere, even while typing in a field
        if any(ismember(e.Modifier, {'command', 'control'})) && any(strcmp(e.Key, {'q', 'w'}))
            onClose();
            return;
        end
        try
            obj = fig.CurrentObject;
            if isa(obj, 'matlab.ui.control.NumericEditField') || isa(obj, 'matlab.ui.control.EditField') ...
                    || isa(obj, 'matlab.ui.control.Table') || isa(obj, 'matlab.ui.control.DropDown')
                if ~strcmp(e.Key, 'escape')
                    return;                 % typing in a field: arrows move the cursor, not the belts
                end
            end
        catch
        end
        step = str2double(keyStep.Value);
        switch e.Key
            case 'rightarrow', jog(1, step);
            case 'leftarrow',  jog(1, -step);
            case 'uparrow',    jog(2, step);
            case 'downarrow',  jog(2, -step);
            case 'escape',     stopNow();
        end
    end

    function styleAll()
        % xicarus look on every control: black background, white text, monospace
        for o = findall(fig).'
            trySet(o, 'FontName', MONO);
            switch class(o)
                case 'matlab.ui.Figure'
                    trySet(o, 'Color', BLACK);
                case 'matlab.ui.container.GridLayout'
                    trySet(o, 'BackgroundColor', BLACK);
                case 'matlab.ui.container.Panel'
                    trySet(o, 'BackgroundColor', BLACK);
                    trySet(o, 'ForegroundColor', W75);
                    trySet(o, 'BorderColor', W35);
                case {'matlab.ui.control.Button', 'matlab.ui.control.NumericEditField', ...
                        'matlab.ui.control.EditField', 'matlab.ui.control.DropDown'}
                    trySet(o, 'BackgroundColor', BLACK);
                    trySet(o, 'FontColor', WHITE);
                case {'matlab.ui.control.Label', 'matlab.ui.control.CheckBox'}
                    trySet(o, 'FontColor', WHITE);
                case 'matlab.ui.control.TextArea'
                    trySet(o, 'BackgroundColor', BLACK);
                    trySet(o, 'FontColor', W75);
                case 'matlab.ui.control.Table'
                    trySet(o, 'BackgroundColor', [BLACK; 0.07 0.07 0.07]);
                    trySet(o, 'ForegroundColor', WHITE);
                case 'matlab.ui.control.UIAxes'
                    o.Color = BLACK;
                    o.XColor = W55;
                    o.YColor = W55;
                    o.XLabel.Color = W75;
            end
        end
    end

    function trySet(o, prop, val)
        if isprop(o, prop)
            try
                o.(prop) = val;
            catch
            end
        end
    end

    function onClose()
        shutdown();
        delete(fig);
    end

    function shutdown()
        % quitting: stop the belts, free the port (MicroPico stays disconnected, so the final program
        % or anything else can open it), save calibration changes nobody saved. Runs on Cmd+Q, the
        % close button, and when MATLAB deletes the window (quitting MATLAB, running belt_bench again).
        if closing
            return;
        end
        closing = true;
        wantLink = false;
        try
            ts = timerfind('Tag', TIMER_TAG);
            stop(ts);
            delete(ts(isvalid(ts)));
        catch
        end
        if ~isempty(p)
            stopBelts();
            try
                configureCallback(p, "off");
                delete(p);
            catch
            end
            p = [];
        end
        if dirty
            try
                base = saveFiles();
                fprintf('belt_bench: calibration changes since the last save were written to %s*\n', base);
            catch ME
                fprintf('belt_bench: couldn''t save the unsaved calibration: %s\n', ME.message);
            end
        end
    end

    function s = state()
        s = struct('connected', ~isempty(p), 'port', linkPort, 'wantLink', wantLink, ...
            'programUp', programUp, 'picoProgram', picoProgram, 'uploading', uploading, 'busy', busy, 'current', current, 'queue', queue, ...
            'pos', pos, 'cfg', cfg, 'snailStops', snailStops, 'mineStops', mineStops, ...
            'timing', {timing}, 'log', {logArea.Value}, 'status', statusLbl.Text);
    end
end
