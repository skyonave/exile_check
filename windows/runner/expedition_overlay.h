#pragma once
#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterGameOverlays(flutter::BinaryMessenger* messenger, HWND owner);
void ClearGameOverlays();
