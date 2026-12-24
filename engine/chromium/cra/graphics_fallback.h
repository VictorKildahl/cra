// Chromium giving up on the GPU (GitHub #2637): after three crashes of the GPU process close together it draws on the
// CPU until the app restarts, and nothing says why video got slow. Cra's app offers to relaunch.
#ifndef CRA_GRAPHICS_FALLBACK_H_
#define CRA_GRAPHICS_FALLBACK_H_

#import <Foundation/Foundation.h>

namespace cra {

// Runs `done` on the main thread, once, when Chromium moves from the GPU to the CPU while it runs. Never on a Mac
// that starts without a GPU (some virtual machines, --disable-gpu). Called once Chromium is up.
void WatchGraphicsFallback(void (^done)(void));

}  // namespace cra

#endif  // CRA_GRAPHICS_FALLBACK_H_
