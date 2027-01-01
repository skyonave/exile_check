#pragma once

#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterGameInput(flutter::BinaryMessenger* messenger, HWND owner);
void HandleGameInput(UINT message, WPARAM wparam, LPARAM lparam);
void ClearGameInput();
