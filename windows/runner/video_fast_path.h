#ifndef RUNNER_VIDEO_FAST_PATH_H_
#define RUNNER_VIDEO_FAST_PATH_H_

// Lets libmpv use its copy-free hardware video path with the bundled ANGLE (see video_fast_path.cpp).
// Returns false if it could not be set up; playback then works as before, copying frames.
bool EnableVideoFastPath();

#endif  // RUNNER_VIDEO_FAST_PATH_H_
