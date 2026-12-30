// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

#ifndef RUNNER_CORE_MODAL_GUARD_H_
#define RUNNER_CORE_MODAL_GUARD_H_

#include <cstdint>

namespace piq_win {

// Coordinates lifetime, nested modal-loop deferral (IFileOpenDialog::Show,
// IFileSaveDialog::Show, TrackPopupMenuEx), and vault lock-epoch checks so
// reentrant WM_CLOSE / WM_ENDSESSION / tray actions cannot trigger UAF or
// write plaintext exports after the vault locks (WIN-005).
class ModalGuard {
 public:
  ModalGuard() noexcept = default;

  ModalGuard(const ModalGuard&) = delete;
  ModalGuard& operator=(const ModalGuard&) = delete;

  bool is_alive() const noexcept { return alive_; }
  void MarkAlive() noexcept {
    alive_ = true;
    deferred_close_ = false;
    modal_depth_ = 0;
  }
  void MarkDestroyed() noexcept { alive_ = false; }

  uint32_t modal_depth() const noexcept { return modal_depth_; }
  bool is_modal_active() const noexcept { return modal_depth_ > 0; }

  void EnterModal() noexcept { ++modal_depth_; }
  void ExitModal() noexcept {
    if (modal_depth_ > 0) {
      --modal_depth_;
    }
  }

  // Returns true if teardown should be deferred until the outermost modal
  // loop exits. Also records deferred_close_ when true.
  bool DeferCloseIfModal() noexcept {
    if (modal_depth_ > 0) {
      deferred_close_ = true;
      return true;
    }
    return false;
  }

  bool has_deferred_close() const noexcept { return deferred_close_; }

  // Returns true and clears the deferred close flag only once all modal loops
  // have completely unwound.
  bool ConsumeDeferredClose() noexcept {
    if (modal_depth_ == 0 && deferred_close_) {
      deferred_close_ = false;
      return true;
    }
    return false;
  }

  uint64_t lock_epoch() const noexcept { return lock_epoch_; }
  void BumpLockEpoch() noexcept { ++lock_epoch_; }

  // Verifies the object is still alive and no vault lock occurred since
  // |captured_lock_epoch| was snapshotted.
  bool CanCommitExport(uint64_t captured_lock_epoch) const noexcept {
    return alive_ && lock_epoch_ == captured_lock_epoch;
  }

 private:
  bool alive_ = true;
  bool deferred_close_ = false;
  uint32_t modal_depth_ = 0;
  uint64_t lock_epoch_ = 0;
};

// RAII scope bracketing a single nested Win32 modal loop.
class ModalScope {
 public:
  explicit ModalScope(ModalGuard* guard) noexcept : guard_(guard) {
    if (guard_ != nullptr) {
      guard_->EnterModal();
    }
  }

  ~ModalScope() noexcept {
    if (guard_ != nullptr) {
      guard_->ExitModal();
    }
  }

  ModalScope(const ModalScope&) = delete;
  ModalScope& operator=(const ModalScope&) = delete;

 private:
  ModalGuard* guard_ = nullptr;
};

}  // namespace piq_win

#endif  // RUNNER_CORE_MODAL_GUARD_H_
