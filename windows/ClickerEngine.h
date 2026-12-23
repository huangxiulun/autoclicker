#pragma once

#include <windows.h>

#include <atomic>
#include <chrono>
#include <mutex>
#include <random>
#include <string>
#include <thread>

enum class ClickerState {
    Idle,
    Countdown,
    Running,
    Paused,
    Finished
};

struct ClickerConfig {
    double interval = 0.1;
    double jitter = 0.02;
    double hold = 0.02;
    double holdJitter = 0.005;
    double duration = 0.0;
    int clickLimit = 0;
    bool stopOnMove = false;
};

ClickerConfig ClampClickerConfig(ClickerConfig config);

struct ClickerSnapshot {
    ClickerState state = ClickerState::Idle;
    std::wstring status = L"就绪";
    int clicks = 0;
    int clickLimit = 0;
    double elapsed = 0.0;
    bool working = false;
};

class ClickerEngine {
public:
    ClickerEngine() = default;
    ~ClickerEngine();

    ClickerEngine(const ClickerEngine&) = delete;
    ClickerEngine& operator=(const ClickerEngine&) = delete;

    void SetOwnerWindow(HWND ownerWindow);
    ClickerSnapshot Snapshot() const;
    void Start(ClickerConfig config);
    void Stop(const std::wstring& reason = L"已停止");
    void PauseOrResume();
    void Shutdown();

private:
    using Clock = std::chrono::steady_clock;

    void Run(ClickerConfig config);
    bool WaitChecking(double seconds);
    void PollHotkeys();
    bool StopRequested() const;
    void Finish(const std::wstring& status, ClickerState state);
    void SetStatus(const std::wstring& status);
    double ElapsedLocked(Clock::time_point now) const;
    bool IsPointInOwnWindow(POINT point) const;
    bool SendMouse(DWORD flags) const;
    void EnsureMouseUp();
    static double RandomDuration(double base, double jitter, double minimum, std::mt19937& rng);
    static double Seconds(Clock::duration duration);

    mutable std::mutex mutex_;
    std::atomic<HWND> ownerWindow_{nullptr};
    std::thread worker_;

    ClickerState state_ = ClickerState::Idle;
    ClickerState phase_ = ClickerState::Idle;
    std::wstring status_ = L"就绪";
    int clicks_ = 0;
    int activeClickLimit_ = 0;
    double elapsed_ = 0.0;
    double elapsedBeforePause_ = 0.0;
    bool stopRequested_ = false;
    bool paused_ = false;
    bool f8WasDown_ = false;

    Clock::time_point resumedAt_{};
    Clock::time_point nextClickAt_{};

    std::atomic<bool> mouseDown_{false};
};
