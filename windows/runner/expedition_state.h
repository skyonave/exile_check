#pragma once
#include <atomic>

// The UI timer can hide the labels on a brief Alt+Tab between two scans.
// Invalidate the worker's previous hash so the same page gets painted again.
inline std::atomic_bool expedition_labels_lost{false};
