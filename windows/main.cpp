#include <windows.h>
#include <commctrl.h>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdlib>
#include <cwchar>
#include <cwctype>
#include <string>

#include "ClickerEngine.h"
#include "resource.h"

namespace {

constexpr wchar_t kWindowClass[] = L"AutoClickerMainWindow";
constexpr wchar_t kWindowTitle[] = L"自动点击器";
constexpr UINT_PTR kRefreshTimer = 1;
constexpr UINT kRefreshIntervalMs = 50;
constexpr wchar_t kSettingsSection[] = L"AutoClicker";

struct RowControls {
    HWND label = nullptr;
    HWND edit = nullptr;
    HWND suffix = nullptr;
};

struct App {
    HINSTANCE instance = nullptr;
    HWND hwnd = nullptr;
    ClickerEngine engine;
    UINT dpi = 96;
    HFONT font = nullptr;
    HFONT boldFont = nullptr;
    HBRUSH background = nullptr;

    HWND title = nullptr;
    HWND state = nullptr;
    HWND groupStatus = nullptr;
    HWND status = nullptr;
    HWND count = nullptr;
    HWND progress = nullptr;
    HWND groupSettings = nullptr;
    RowControls rows[6]{};
    HWND chkStopOnMove = nullptr;
    HWND chkTopmost = nullptr;
    HWND btnStart = nullptr;
    HWND btnPause = nullptr;
    HWND btnStop = nullptr;
    HWND hotkeyHint = nullptr;
    HWND elapsed = nullptr;

    double activeDuration = 0.0;

    std::wstring shownState;
    std::wstring shownStatus;
    std::wstring shownCount;
    std::wstring shownElapsed;
    std::wstring shownPauseLabel;
    ClickerState currentState = ClickerState::Idle;
    bool shownWorking = true;
    int shownProgress = -1;
};

const wchar_t* const kEditKeys[6] = {
    L"interval", L"jitter", L"hold", L"holdJitter", L"duration", L"clicks",
};

const wchar_t* const kFieldNames[6] = {
    L"间隔", L"波动", L"按压", L"按压波动", L"持续", L"次数",
};

int Dp(const App& app, int value) {
    return MulDiv(value, static_cast<int>(app.dpi), 96);
}

HFONT CreateUiFont(UINT dpi, int points, bool bold) {
    return CreateFontW(
        -MulDiv(points, static_cast<int>(dpi), 72), 0, 0, 0,
        bold ? FW_SEMIBOLD : FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_DONTCARE, L"Microsoft YaHei UI");
}

bool IsChecked(HWND checkbox) {
    return SendMessageW(checkbox, BM_GETCHECK, 0, 0) == BST_CHECKED;
}

void SetChecked(HWND checkbox, bool checked) {
    SendMessageW(checkbox, BM_SETCHECK, checked ? BST_CHECKED : BST_UNCHECKED, 0);
}

void SetFont(HWND control, HFONT font) {
    if (control && font) {
        SendMessageW(control, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    }
}

HWND CreateChild(const App& app, const wchar_t* cls, const wchar_t* text, DWORD style, int id, DWORD exStyle = 0) {
    return CreateWindowExW(
        exStyle, cls, text, WS_CHILD | WS_VISIBLE | style, 0, 0, 10, 10,
        app.hwnd, reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)), app.instance, nullptr);
}

void ApplyFonts(const App& app) {
    for (int i = 0; i < 6; ++i) {
        SetFont(app.rows[i].label, app.font);
        SetFont(app.rows[i].edit, app.font);
        SetFont(app.rows[i].suffix, app.font);
    }
    HWND controls[] = {
        app.state, app.groupStatus, app.status, app.count, app.groupSettings,
        app.chkStopOnMove, app.chkTopmost, app.btnStart, app.btnPause, app.btnStop,
        app.hotkeyHint, app.elapsed,
    };
    for (HWND control : controls) {
        SetFont(control, app.font);
    }
    SetFont(app.title, app.boldFont);
}

void CreateControls(App& app) {
    app.title = CreateChild(app, L"STATIC", L"自动点击器", SS_LEFT | SS_NOPREFIX, IDC_TITLE);
    app.state = CreateChild(app, L"STATIC", L"就绪", SS_RIGHT | SS_NOPREFIX, IDC_STATE);
    app.groupStatus = CreateChild(app, L"BUTTON", L"状态", BS_GROUPBOX, IDC_GROUP_STATUS);
    app.status = CreateChild(app, L"STATIC", L"就绪", SS_LEFT | SS_NOPREFIX | SS_ENDELLIPSIS, IDC_STATUS);
    app.count = CreateChild(app, L"STATIC", L"0 / 1000", SS_RIGHT | SS_NOPREFIX, IDC_COUNT);
    app.progress = CreateWindowExW(0, PROGRESS_CLASSW, nullptr,
        WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, app.hwnd,
        reinterpret_cast<HMENU>(static_cast<INT_PTR>(IDC_PROGRESS)), app.instance, nullptr);
    SendMessageW(app.progress, PBM_SETRANGE32, 0, 1000);

    app.groupSettings = CreateChild(app, L"BUTTON", L"参数", BS_GROUPBOX, IDC_GROUP_SETTINGS);

    struct RowDef {
        int id;
        const wchar_t* label;
        const wchar_t* suffix;
        const wchar_t* value;
    };
    const RowDef defs[6] = {
        {IDC_EDIT_INTERVAL, L"间隔", L"s", L"0.1"},
        {IDC_EDIT_JITTER, L"波动", L"±s", L"0.02"},
        {IDC_EDIT_HOLD, L"按压", L"s", L"0.02"},
        {IDC_EDIT_HOLD_JITTER, L"按压波动", L"±s", L"0.005"},
        {IDC_EDIT_DURATION, L"持续", L"s / 0 不限", L"0"},
        {IDC_EDIT_CLICKS, L"次数", L"0 不限", L"1000"},
    };
    for (int i = 0; i < 6; ++i) {
        app.rows[i].label = CreateChild(app, L"STATIC", defs[i].label, SS_LEFT | SS_NOPREFIX, 0);
        app.rows[i].edit = CreateChild(app, L"EDIT", defs[i].value,
            WS_TABSTOP | ES_AUTOHSCROLL, defs[i].id, WS_EX_CLIENTEDGE);
        app.rows[i].suffix = CreateChild(app, L"STATIC", defs[i].suffix, SS_LEFT | SS_NOPREFIX, 0);
    }

    app.chkStopOnMove = CreateChild(app, L"BUTTON", L"鼠标移动超过约 30 像素时停止",
        BS_AUTOCHECKBOX | WS_TABSTOP, IDC_CHK_STOPONMOVE);
    app.chkTopmost = CreateChild(app, L"BUTTON", L"窗口置顶（一直显示在最前面）",
        BS_AUTOCHECKBOX | WS_TABSTOP, IDC_CHK_TOPMOST);

    app.btnStart = CreateChild(app, L"BUTTON", L"开始", BS_PUSHBUTTON | WS_TABSTOP, IDC_BTN_START);
    app.btnPause = CreateChild(app, L"BUTTON", L"暂停", BS_PUSHBUTTON | WS_TABSTOP, IDC_BTN_PAUSE);
    app.btnStop = CreateChild(app, L"BUTTON", L"停止", BS_PUSHBUTTON | WS_TABSTOP, IDC_BTN_STOP);

    app.hotkeyHint = CreateChild(app, L"STATIC", L"F8 全局暂停/继续 · ESC 全局停止", SS_LEFT | SS_NOPREFIX, IDC_HOTKEY);
    app.elapsed = CreateChild(app, L"STATIC", L"0.0s", SS_RIGHT | SS_NOPREFIX, IDC_ELAPSED);

    ApplyFonts(app);
}

void Layout(const App& app) {
    auto move = [&](HWND control, int x, int y, int w, int h) {
        MoveWindow(control, Dp(app, x), Dp(app, y), Dp(app, w), Dp(app, h), TRUE);
    };

    move(app.title, 16, 12, 180, 28);
    move(app.state, 220, 17, 184, 20);

    move(app.groupStatus, 12, 48, 396, 74);
    move(app.status, 26, 68, 236, 22);
    move(app.count, 262, 68, 132, 22);
    move(app.progress, 26, 96, 368, 14);

    move(app.groupSettings, 12, 132, 396, 192);
    for (int i = 0; i < 6; ++i) {
        const int y = 156 + i * 26;
        move(app.rows[i].label, 26, y + 1, 68, 20);
        move(app.rows[i].edit, 96, y, 100, 22);
        move(app.rows[i].suffix, 204, y + 1, 190, 20);
    }

    move(app.chkStopOnMove, 18, 334, 360, 20);
    move(app.chkTopmost, 18, 358, 360, 20);

    move(app.btnStart, 16, 390, 124, 32);
    move(app.btnPause, 148, 390, 124, 32);
    move(app.btnStop, 280, 390, 124, 32);

    move(app.hotkeyHint, 16, 438, 280, 18);
    move(app.elapsed, 300, 438, 104, 18);
}

std::wstring SettingsFilePath() {
    wchar_t buffer[MAX_PATH] = {};
    const DWORD length = GetEnvironmentVariableW(L"APPDATA", buffer, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
        return std::wstring();
    }
    std::wstring directory = std::wstring(buffer) + L"\\AutoClickerGUI";
    CreateDirectoryW(directory.c_str(), nullptr);
    return directory + L"\\settings.ini";
}

std::wstring GetEditText(HWND edit) {
    const int length = GetWindowTextLengthW(edit);
    if (length <= 0) {
        return std::wstring();
    }
    std::wstring text(static_cast<size_t>(length) + 1, L'\0');
    const int copied = GetWindowTextW(edit, text.data(), length + 1);
    text.resize(static_cast<size_t>(std::max(copied, 0)));
    return text;
}

std::wstring Trim(const std::wstring& text) {
    size_t begin = 0;
    size_t end = text.size();
    while (begin < end && std::iswspace(text[begin])) {
        ++begin;
    }
    while (end > begin && std::iswspace(text[end - 1])) {
        --end;
    }
    return text.substr(begin, end - begin);
}

bool ParseDouble(const std::wstring& text, double& value) {
    const std::wstring trimmed = Trim(text);
    if (trimmed.empty()) {
        return false;
    }
    wchar_t* end = nullptr;
    errno = 0;
    const double parsed = std::wcstod(trimmed.c_str(), &end);
    if (end == trimmed.c_str() || errno == ERANGE || *end != L'\0' || !std::isfinite(parsed)) {
        return false;
    }
    value = parsed;
    return true;
}

bool ParseInt(const std::wstring& text, int& value) {
    const std::wstring trimmed = Trim(text);
    if (trimmed.empty()) {
        return false;
    }
    wchar_t* end = nullptr;
    errno = 0;
    const long parsed = std::wcstol(trimmed.c_str(), &end, 10);
    if (end == trimmed.c_str() || errno == ERANGE || *end != L'\0') {
        return false;
    }
    value = static_cast<int>(parsed);
    return true;
}

std::wstring FormatDouble(double value) {
    wchar_t buffer[64] = {};
    std::swprintf(buffer, 64, L"%.6g", value);
    return buffer;
}

std::wstring ReadSetting(const std::wstring& path, const wchar_t* key) {
    if (path.empty()) {
        return std::wstring();
    }
    wchar_t buffer[128] = {};
    GetPrivateProfileStringW(kSettingsSection, key, L"", buffer, 128, path.c_str());
    return buffer;
}

void WriteSetting(const std::wstring& path, const wchar_t* key, const std::wstring& value) {
    if (path.empty()) {
        return;
    }
    WritePrivateProfileStringW(kSettingsSection, key, value.c_str(), path.c_str());
}

void SaveSettings(const App& app) {
    const std::wstring path = SettingsFilePath();
    if (path.empty()) {
        return;
    }
    for (int i = 0; i < 6; ++i) {
        WriteSetting(path, kEditKeys[i], GetEditText(app.rows[i].edit));
    }
    WriteSetting(path, L"stopOnMove", IsChecked(app.chkStopOnMove) ? L"1" : L"0");
    WriteSetting(path, L"topmost", IsChecked(app.chkTopmost) ? L"1" : L"0");
}

void LoadSettings(App& app) {
    const std::wstring path = SettingsFilePath();
    if (path.empty()) {
        return;
    }
    for (int i = 0; i < 6; ++i) {
        const std::wstring value = ReadSetting(path, kEditKeys[i]);
        if (!value.empty()) {
            SetWindowTextW(app.rows[i].edit, value.c_str());
        }
    }
    SetChecked(app.chkStopOnMove, ReadSetting(path, L"stopOnMove") == L"1");
    SetChecked(app.chkTopmost, ReadSetting(path, L"topmost") == L"1");
}

void ApplyTopmost(const App& app) {
    const bool topmost = IsChecked(app.chkTopmost);
    SetWindowPos(app.hwnd, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

const wchar_t* StateLabel(ClickerState state) {
    switch (state) {
    case ClickerState::Countdown: return L"倒计时";
    case ClickerState::Running: return L"运行中";
    case ClickerState::Paused: return L"已暂停";
    case ClickerState::Finished: return L"完成";
    case ClickerState::Idle:
    default: return L"就绪";
    }
}

void UpdateUi(App& app) {
    const ClickerSnapshot snap = app.engine.Snapshot();
    app.currentState = snap.state;

    const wchar_t* stateLabel = StateLabel(snap.state);
    if (app.shownState != stateLabel) {
        SetWindowTextW(app.state, stateLabel);
        app.shownState = stateLabel;
        InvalidateRect(app.state, nullptr, TRUE);
    }

    if (app.shownStatus != snap.status) {
        SetWindowTextW(app.status, snap.status.c_str());
        app.shownStatus = snap.status;
    }

    int displayLimit = snap.clickLimit;
    if (snap.state == ClickerState::Idle && snap.clicks == 0) {
        int typedLimit = 0;
        if (ParseInt(GetEditText(app.rows[5].edit), typedLimit)) {
            displayLimit = std::clamp(typedLimit, 0, 1000000);
        }
    }
    const std::wstring countText = std::to_wstring(snap.clicks)
        + (displayLimit > 0
            ? L" / " + std::to_wstring(displayLimit)
            : L" / 不限");
    if (app.shownCount != countText) {
        SetWindowTextW(app.count, countText.c_str());
        app.shownCount = countText;
    }

    wchar_t elapsedBuffer[32] = {};
    std::swprintf(elapsedBuffer, 32, L"%.1fs", snap.elapsed);
    if (app.shownElapsed != elapsedBuffer) {
        SetWindowTextW(app.elapsed, elapsedBuffer);
        app.shownElapsed = elapsedBuffer;
    }

    int position = 0;
    if (displayLimit > 0) {
        position = snap.clicks * 1000 / displayLimit;
    } else if (app.activeDuration > 0.0) {
        position = static_cast<int>(snap.elapsed / app.activeDuration * 1000.0);
    }
    position = std::clamp(position, 0, 1000);
    if (app.shownProgress != position) {
        SendMessageW(app.progress, PBM_SETPOS, static_cast<WPARAM>(position), 0);
        app.shownProgress = position;
    }

    const wchar_t* pauseLabel = snap.state == ClickerState::Countdown ? L"取消"
        : snap.state == ClickerState::Paused ? L"继续" : L"暂停";
    if (app.shownPauseLabel != pauseLabel) {
        SetWindowTextW(app.btnPause, pauseLabel);
        app.shownPauseLabel = pauseLabel;
    }

    if (app.shownWorking != snap.working) {
        EnableWindow(app.btnStart, !snap.working);
        EnableWindow(app.btnPause, snap.working);
        app.shownWorking = snap.working;
    }
}

bool ReadConfigFromEdits(const App& app, ClickerConfig& config, int& badRow) {
    double doubles[5] = {};
    for (int i = 0; i < 5; ++i) {
        if (!ParseDouble(GetEditText(app.rows[i].edit), doubles[i])) {
            badRow = i;
            return false;
        }
    }
    int clicks = 0;
    if (!ParseInt(GetEditText(app.rows[5].edit), clicks)) {
        badRow = 5;
        return false;
    }
    config.interval = doubles[0];
    config.jitter = doubles[1];
    config.hold = doubles[2];
    config.holdJitter = doubles[3];
    config.duration = doubles[4];
    config.clickLimit = clicks;
    config.stopOnMove = IsChecked(app.chkStopOnMove);
    return true;
}

void WriteConfigToEdits(const App& app, const ClickerConfig& config) {
    SetWindowTextW(app.rows[0].edit, FormatDouble(config.interval).c_str());
    SetWindowTextW(app.rows[1].edit, FormatDouble(config.jitter).c_str());
    SetWindowTextW(app.rows[2].edit, FormatDouble(config.hold).c_str());
    SetWindowTextW(app.rows[3].edit, FormatDouble(config.holdJitter).c_str());
    SetWindowTextW(app.rows[4].edit, FormatDouble(config.duration).c_str());
    SetWindowTextW(app.rows[5].edit, std::to_wstring(config.clickLimit).c_str());
}

void OnStart(App& app) {
    const ClickerSnapshot snap = app.engine.Snapshot();
    if (snap.working) {
        return;
    }

    ClickerConfig config;
    int badRow = -1;
    if (!ReadConfigFromEdits(app, config, badRow)) {
        const std::wstring message = std::wstring(L"「") + kFieldNames[badRow] + L"」需要填写有效数字。";
        MessageBoxW(app.hwnd, message.c_str(), L"参数无效", MB_OK | MB_ICONWARNING);
        SetFocus(app.rows[badRow].edit);
        return;
    }

    config = ClampClickerConfig(config);
    WriteConfigToEdits(app, config);
    app.activeDuration = config.duration;
    app.engine.Start(config);
    SaveSettings(app);
    UpdateUi(app);
}

void OnPause(App& app) {
    const ClickerSnapshot snap = app.engine.Snapshot();
    if (snap.state == ClickerState::Countdown) {
        app.engine.Stop(L"已取消");
    } else {
        app.engine.PauseOrResume();
    }
    UpdateUi(app);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    App* app = reinterpret_cast<App*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

    switch (msg) {
    case WM_NCCREATE: {
        auto* create = reinterpret_cast<CREATESTRUCTW*>(lParam);
        app = static_cast<App*>(create->lpCreateParams);
        app->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(app));
        return TRUE;
    }
    case WM_COMMAND:
        if (app) {
            const int id = LOWORD(wParam);
            if (id == IDOK || id == IDCANCEL) {
                return 0;
            }
            if (HIWORD(wParam) != BN_CLICKED) {
                break;
            }
            switch (id) {
            case IDC_BTN_START:
                OnStart(*app);
                return 0;
            case IDC_BTN_PAUSE:
                OnPause(*app);
                return 0;
            case IDC_BTN_STOP:
                app->engine.Stop();
                UpdateUi(*app);
                return 0;
            case IDC_CHK_TOPMOST:
                ApplyTopmost(*app);
                SaveSettings(*app);
                return 0;
            case IDC_CHK_STOPONMOVE:
                SaveSettings(*app);
                return 0;
            default:
                break;
            }
        }
        break;
    case WM_TIMER:
        if (app && wParam == kRefreshTimer) {
            UpdateUi(*app);
            return 0;
        }
        break;
    case WM_CTLCOLORSTATIC:
        if (app) {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            HWND control = reinterpret_cast<HWND>(lParam);
            if (control == app->state) {
                switch (app->currentState) {
                case ClickerState::Running: SetTextColor(hdc, RGB(21, 128, 61)); break;
                case ClickerState::Countdown:
                case ClickerState::Paused: SetTextColor(hdc, RGB(180, 83, 9)); break;
                case ClickerState::Finished: SetTextColor(hdc, RGB(29, 78, 216)); break;
                case ClickerState::Idle:
                default: SetTextColor(hdc, RGB(75, 85, 99)); break;
                }
            } else {
                SetTextColor(hdc, GetSysColor(COLOR_WINDOWTEXT));
            }
            SetBkColor(hdc, GetSysColor(COLOR_BTNFACE));
            return static_cast<LRESULT>(reinterpret_cast<LONG_PTR>(app->background));
        }
        break;
    case WM_ERASEBKGND:
        if (app) {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            RECT rect{};
            GetClientRect(hwnd, &rect);
            FillRect(hdc, &rect, app->background);
            return 1;
        }
        break;
    case WM_DPICHANGED:
        if (app) {
            app->dpi = HIWORD(wParam);
            HFONT oldFont = app->font;
            HFONT oldBold = app->boldFont;
            app->font = CreateUiFont(app->dpi, 9, false);
            app->boldFont = CreateUiFont(app->dpi, 13, true);
            ApplyFonts(*app);
            DeleteObject(oldFont);
            DeleteObject(oldBold);
            Layout(*app);
            const RECT* suggested = reinterpret_cast<const RECT*>(lParam);
            SetWindowPos(hwnd, nullptr, suggested->left, suggested->top,
                suggested->right - suggested->left, suggested->bottom - suggested->top,
                SWP_NOZORDER | SWP_NOACTIVATE);
            return 0;
        }
        break;
    case WM_CLOSE:
        if (app) {
            SaveSettings(*app);
        }
        break;
    case WM_DESTROY:
        if (app) {
            KillTimer(hwnd, kRefreshTimer);
            app->engine.Shutdown();
        }
        PostQuitMessage(0);
        return 0;
    default:
        break;
    }

    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int showCommand) {
    INITCOMMONCONTROLSEX commonControls{};
    commonControls.dwSize = sizeof(commonControls);
    commonControls.dwICC = ICC_STANDARD_CLASSES | ICC_PROGRESS_CLASS | ICC_WIN95_CLASSES;
    InitCommonControlsEx(&commonControls);

    App app;
    app.instance = instance;
    app.background = GetSysColorBrush(COLOR_BTNFACE);
    HDC screen = GetDC(nullptr);
    app.dpi = screen ? static_cast<UINT>(GetDeviceCaps(screen, LOGPIXELSX)) : 96;
    if (screen) {
        ReleaseDC(nullptr, screen);
    }
    if (app.dpi == 0) {
        app.dpi = 96;
    }
    app.font = CreateUiFont(app.dpi, 9, false);
    app.boldFont = CreateUiFont(app.dpi, 13, true);

    WNDCLASSEXW windowClass{};
    windowClass.cbSize = sizeof(windowClass);
    windowClass.style = CS_HREDRAW | CS_VREDRAW;
    windowClass.lpfnWndProc = WndProc;
    windowClass.hInstance = instance;
    windowClass.hIcon = static_cast<HICON>(
        LoadImageW(instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 0, 0, LR_DEFAULTSIZE));
    windowClass.hIconSm = static_cast<HICON>(
        LoadImageW(instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
            GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.hbrBackground = app.background;
    windowClass.lpszClassName = kWindowClass;
    if (!RegisterClassExW(&windowClass)) {
        return 1;
    }

    const DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    RECT frame{0, 0, Dp(app, 420), Dp(app, 470)};
    AdjustWindowRectEx(&frame, style, FALSE, 0);
    const int width = frame.right - frame.left;
    const int height = frame.bottom - frame.top;
    const int x = std::max(0, (GetSystemMetrics(SM_CXSCREEN) - width) / 2);
    const int y = std::max(0, (GetSystemMetrics(SM_CYSCREEN) - height) / 2);

    app.hwnd = CreateWindowExW(0, kWindowClass, kWindowTitle, style | WS_CLIPCHILDREN,
        x, y, width, height, nullptr, nullptr, instance, &app);
    if (!app.hwnd) {
        return 1;
    }

    app.engine.SetOwnerWindow(app.hwnd);

    CreateControls(app);
    Layout(app);
    LoadSettings(app);
    ApplyTopmost(app);
    UpdateUi(app);

    SetTimer(app.hwnd, kRefreshTimer, kRefreshIntervalMs, nullptr);
    ShowWindow(app.hwnd, showCommand == SW_SHOWDEFAULT ? SW_SHOWNORMAL : showCommand);
    UpdateWindow(app.hwnd);

    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        if (!IsDialogMessageW(app.hwnd, &message)) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }

    DeleteObject(app.font);
    DeleteObject(app.boldFont);
    return static_cast<int>(message.wParam);
}
