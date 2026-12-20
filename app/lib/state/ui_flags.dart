/// Build-time switches for this fork.
///
/// Keep the upstream code in place and only hide the surfaces: the automatic
/// sync merges upstream without conflicts, and flipping a flag back restores
/// everything.
library;

/// This fork runs entirely on third-party providers (freepi pool, custom
/// endpoints). The official DeepSeek account sign-in and its balance are never
/// used, so their screens stay out of the way.
const bool kHideDeepSeekAccount = true;
