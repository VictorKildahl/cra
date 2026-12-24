// graphics_fallback.h says what this is.

#include "cra/graphics_fallback.h"

#include "base/no_destructor.h"
#include "content/public/browser/gpu_data_manager.h"
#include "content/public/browser/gpu_data_manager_observer.h"

namespace cra {
namespace {

class FallbackWatch : public content::GpuDataManagerObserver {
 public:
  FallbackWatch() { content::GpuDataManager::GetInstance()->AddObserver(this); }

  void SetDone(void (^done)(void)) {
    done_ = [done copy];
    Tell();
  }

  // Told after Chromium has counted the crash and fallen back, if it does. A crash that leaves the GPU in use and a
  // later one that doesn't are a fallback; a Mac whose GPU Chromium never uses has only the second kind.
  void OnGpuProcessCrashed() override {
    if (content::GpuDataManager::GetInstance()->HardwareAccelerationEnabled()) {
      crashed_with_gpu_ = true;
    } else if (crashed_with_gpu_) {
      fell_back_ = true;
      Tell();
    }
  }

 private:
  void Tell() {
    if (!fell_back_ || told_ || !done_) {
      return;
    }
    told_ = true;
    dispatch_async(dispatch_get_main_queue(), done_);
  }

  void (^done_)(void) = nil;
  bool crashed_with_gpu_ = false;
  bool fell_back_ = false;
  bool told_ = false;
};

}  // namespace

void WatchGraphicsFallback(void (^done)(void)) {
  static base::NoDestructor<FallbackWatch> watch;
  watch->SetDone(done);
}

}  // namespace cra
