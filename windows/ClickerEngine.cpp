#include "ClickerEngine.h"

#include <mmsystem.h>

#include <algorithm>
#include <cmath>

namespace {

class TimerResolutionGuard {
public:
    TimerResolutionGuard() {
        timeBeginPeriod(1);
    }

    ~TimerResolutionGuard() {
        timeEndPeriod(1);
    }

    TimerResolutionGuard(const TimerResolutionGuard&) = delete;
    TimerResolutionGuard& operator=(const TimerResolutionGuard&) = delete;
};

}  // namespace

ClickerConfig ClampClickerConfig(ClickerConfig config) {
    config.interval = std::clamp(config.interval, 0.05, 3600.0);
    config.jitter = std::clamp(config.jitter, 0.0, config.interval);
    config.hold = std::clamp(config.hold, 0.005, 5.0);
    config.holdJitter = std::clamp(config.holdJitter, 0.0, config.hold);
    config.duration = std::clamp(config.duration, 0.0, 86400.0);
    config.clickLimit = std::clamp(config.clickLimit, 0, 1000000);
    return config;
}

ClickerEngine::~ClickerEngine() {
    Shutdown();
}

void ClickerEngine::SetOwnerWindow(HWND ownerWindow) {
    ownerWindow_.store(ownerWindow);
}

ClickerSnapshot ClickerEngine::Snapshot() const {
    ClickerSnapshot snapshot;
    std::lock_guard<std::mutex> lock(mutex_);
    snapshot.state = state_;
    snapshot.status = status_;
    snapshot.clicks = clicks_;
    snapshot.clickLimit = activeClickLimit_;
    snapshot.elapsed = elapsed_;
    snapshot.working = state_ == ClickerState::Countdown
        || state_ == ClickerState::Running
        || state_ == ClickerState::Paused;
    return snapshot;
}

double ClickerEngine::Seconds(Clock::duration duration) {
    return std::chrono::duration<double>(duration).count();
}

double ClickerEngine::ElapsedLocked(Clock::time_point now) const {
    return paused_ ? elapsedBeforePause_ : elapsedBeforePause_ + Seconds(now - resumedAt_);
}

void ClickerEngine::Start(ClickerConfig config) {
    if (worker_.joinable()) {
        bool busy = false;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            busy = state_ == ClickerState::Countdown
                || state_ == ClickerState::Running
                || state_ == ClickerState::Paused;
        }
        if (busy) {
            return;
        }
        worker_.join();
    }

    config = ClampClickerConfig(config);

    const auto now = Clock::now();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        stopRequested_ = false;
        paused_ = false;
        phase_ = ClickerState::Countdown;
        state_ = ClickerState::Countdown;
        status_ = L"3 秒后开始";
        clicks_ = 0;
        activeClickLimit_ = config.clickLimit;
        elapsed_ = 0.0;
        elapsedBeforePause_ = 0.0;
        resumedAt_ = now;
        nextClickAt_ = now;
        f8WasDown_ = (GetAsyncKeyState(VK_F8) & 0x8000) != 0;
    }

    worker_ = std::thread(&ClickerEngine::Run, this, config);
}

void ClickerEngine::Stop(const std::wstring& reason) {
    std::lock_guard<std::mutex> lock(mutex_);
    const bool busy = state_ == ClickerState::Countdown
        || state_ == ClickerState::Running
        || state_ == ClickerState::Paused;
    if (!busy) {
        status_ = L"当前没有运行中的任务";
        return;
    }

    const auto now = Clock::now();
    elapsed_ = ElapsedLocked(now);
    stopRequested_ = true;
    paused_ = false;
    phase_ = ClickerState::Idle;
    state_ = ClickerState::Idle;
    status_ = clicks_ > 0
        ? reason + L", 共点击 " + std::to_wstring(clicks_) + L" 次"
        : reason;
}

void ClickerEngine::PauseOrResume() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (phase_ != ClickerState::Running && phase_ != ClickerState::Paused) {
        return;
    }

    const auto now = Clock::now();
    if (!paused_) {
        elapsedBeforePause_ += Seconds(now - resumedAt_);
        elapsed_ = elapsedBeforePause_;
        paused_ = true;
        phase_ = ClickerState::Paused;
        state_ = ClickerState::Paused;
        status_ = clicks_ > 0
            ? L"已暂停，共点击 " + std::to_wstring(clicks_) + L" 次"
            : L"已暂停";
    } else {
        paused_ = false;
        resumedAt_ = now;
        if (nextClickAt_ < now) {
            nextClickAt_ = now;
        }
        elapsed_ = elapsedBeforePause_;
        phase_ = ClickerState::Running;
        state_ = ClickerState::Running;
        status_ = L"运行中";
    }
}

void ClickerEngine::Shutdown() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        stopRequested_ = true;
        paused_ = false;
        phase_ = ClickerState::Idle;
        if (state_ == ClickerState::Countdown || state_ == ClickerState::Running || state_ == ClickerState::Paused) {
            state_ = ClickerState::Idle;
        }
    }

    if (worker_.joinable()) {
        if (worker_.get_id() != std::this_thread::get_id()) {
            worker_.join();
        }
    }
    EnsureMouseUp();
}

bool ClickerEngine::StopRequested() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return stopRequested_;
}

void ClickerEngine::SetStatus(const std::wstring& status) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!stopRequested_) {
        status_ = status;
    }
}

void ClickerEngine::Finish(const std::wstring& status, ClickerState state) {
    std::lock_guard<std::mutex> lock(mutex_);
    elapsed_ = ElapsedLocked(Clock::now());
    stopRequested_ = true;
    paused_ = false;
    phase_ = state;
    state_ = state;
    status_ = clicks_ > 0
        ? status + L", 共点击 " + std::to_wstring(clicks_) + L" 次"
        : status;
}

void ClickerEngine::PollHotkeys() {
    if ((GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0) {
        Stop(L"已停止 (ESC)");
        return;
    }

    const bool f8Down = (GetAsyncKeyState(VK_F8) & 0x8000) != 0;
    bool pressed = false;
    ClickerState phase = ClickerState::Idle;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        pressed = f8Down && !f8WasDown_;
        f8WasDown_ = f8Down;
        phase = phase_;
    }

    if (!pressed) {
        return;
    }

    if (phase == ClickerState::Countdown) {
        Stop(L"已取消 (F8)");
    } else if (phase == ClickerState::Running || phase == ClickerState::Paused) {
        PauseOrResume();
    }
}

bool ClickerEngine::WaitChecking(double seconds) {
    const auto deadline = Clock::now() + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(seconds));
    while (true) {
        if (StopRequested()) {
            return true;
        }
        PollHotkeys();
        if (StopRequested()) {
            return true;
        }

        const auto now = Clock::now();
        if (now >= deadline) {
            return false;
        }

        const long long remainingMs = static_cast<long long>(
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count()
        );
        const long long chunk = std::clamp<long long>(remainingMs, 1, 10);
        Sleep(static_cast<DWORD>(chunk));
    }
}

bool ClickerEngine::IsPointInOwnWindow(POINT point) const {
    const HWND owner = ownerWindow_.load();
    if (!owner || !IsWindow(owner) || !IsWindowVisible(owner)) {
        return false;
    }

    const HWND hit = WindowFromPoint(point);
    if (!hit) {
        return false;
    }

    return GetAncestor(hit, GA_ROOT) == owner;
}

bool ClickerEngine::SendMouse(DWORD flags) const {
    INPUT input{};
    input.type = INPUT_MOUSE;
    input.mi.dwFlags = flags;
    return SendInput(1, &input, static_cast<int>(sizeof(INPUT))) == 1;
}

void ClickerEngine::EnsureMouseUp() {
    if (mouseDown_.exchange(false)) {
        SendMouse(MOUSEEVENTF_LEFTUP);
    }
}

double ClickerEngine::RandomDuration(double base, double jitter, double minimum, std::mt19937& rng) {
    const double absJitter = std::abs(jitter);
    const double low = std::max(minimum, base - absJitter);
    const double high = std::max(low, base + absJitter);
    std::uniform_real_distribution<double> distribution(low, high);
    return distribution(rng);
}

void ClickerEngine::Run(ClickerConfig config) {
    TimerResolutionGuard timerResolution;

    for (int second = 3; second >= 1; --second) {
        SetStatus(std::to_wstring(second) + L" 秒后开始");
        if (WaitChecking(1.0)) {
            return;
        }
    }

    POINT startPoint{};
    GetCursorPos(&startPoint);

    const auto begin = Clock::now();
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopRequested_) {
            return;
        }
        elapsedBeforePause_ = 0.0;
        elapsed_ = 0.0;
        resumedAt_ = begin;
        nextClickAt_ = begin;
        paused_ = false;
        phase_ = ClickerState::Running;
        state_ = ClickerState::Running;
        status_ = L"运行中";
    }

    std::mt19937 rng(std::random_device{}());

    while (true) {
        if (StopRequested()) {
            break;
        }
        PollHotkeys();
        if (StopRequested()) {
            break;
        }

        bool pausedNow = false;
        double elapsed = 0.0;
        Clock::time_point nextClickAt{};
        {
            std::lock_guard<std::mutex> lock(mutex_);
            const auto now = Clock::now();
            elapsed = ElapsedLocked(now);
            elapsed_ = elapsed;
            pausedNow = paused_;
            nextClickAt = nextClickAt_;
        }

        if (pausedNow) {
            if (WaitChecking(0.01)) {
                break;
            }
            continue;
        }

        if (config.duration > 0 && elapsed >= config.duration) {
            Finish(L"完成：达到持续时间", ClickerState::Finished);
            return;
        }

        int currentClicks = 0;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            currentClicks = clicks_;
        }
        if (config.clickLimit > 0 && currentClicks >= config.clickLimit) {
            Finish(L"完成：达到点击次数", ClickerState::Finished);
            return;
        }

        if (Clock::now() < nextClickAt) {
            const double remaining = Seconds(nextClickAt - Clock::now());
            if (WaitChecking(std::min(remaining, 0.005))) {
                break;
            }
            continue;
        }

        POINT point{};
        if (!GetCursorPos(&point)) {
            point = startPoint;
        }

        if (config.stopOnMove) {
            const double dx = static_cast<double>(point.x - startPoint.x);
            const double dy = static_cast<double>(point.y - startPoint.y);
            if (dx * dx + dy * dy > 900.0) {
                Finish(L"检测到鼠标移动，已停止", ClickerState::Finished);
                return;
            }
        }

        if (IsPointInOwnWindow(point)) {
            {
                std::lock_guard<std::mutex> lock(mutex_);
                if (!stopRequested_) {
                    status_ = L"鼠标在本窗口上，已跳过点击";
                    nextClickAt_ = Clock::now() + std::chrono::milliseconds(100);
                }
            }
            continue;
        }

        if (!SendMouse(MOUSEEVENTF_LEFTDOWN)) {
            SetStatus(L"鼠标点击发送失败");
        } else {
            mouseDown_.store(true);
            {
                std::lock_guard<std::mutex> lock(mutex_);
                ++clicks_;
            }

            const double hold = RandomDuration(config.hold, config.holdJitter, 0.005, rng);
            const bool stoppedDuringHold = WaitChecking(hold);
            const bool upOk = SendMouse(MOUSEEVENTF_LEFTUP);
            if (upOk) {
                mouseDown_.store(false);
            } else {
                Finish(L"鼠标松开失败", ClickerState::Finished);
                EnsureMouseUp();
                return;
            }

            if (stoppedDuringHold) {
                break;
            }
        }

        const double gap = RandomDuration(config.interval, config.jitter, 0.05, rng);
        {
            std::lock_guard<std::mutex> lock(mutex_);
            nextClickAt_ = Clock::now() + std::chrono::duration_cast<Clock::duration>(
                std::chrono::duration<double>(gap)
            );
            if (status_ == L"鼠标在本窗口上，已跳过点击") {
                status_ = L"运行中";
            }
        }
    }

    EnsureMouseUp();
}
