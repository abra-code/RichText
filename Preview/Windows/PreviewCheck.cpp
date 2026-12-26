// Preview/Windows/PreviewCheck.cpp
//
// Shows a file through the registered preview handler as Explorer does, in prevhost.exe, and saves a picture of it.
// Usage: PreviewCheck FILE PICTURE.bmp [SECONDS]

#include <windows.h>
#include <objbase.h>
#include <propsys.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wrl/client.h>
#include <cstdio>
#include <vector>

using Microsoft::WRL::ComPtr;

static bool savePicture(HWND window, const wchar_t *path) {
    RECT area = {};
    GetClientRect(window, &area);
    POINT origin = {};
    ClientToScreen(window, &origin);
    HDC screen = GetDC(nullptr);
    HDC memory = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, area.right, area.bottom);
    HGDIOBJ before = SelectObject(memory, bitmap);
    // The browser draws in another program: copied from the screen, where the window is in front.
    BitBlt(memory, 0, 0, area.right, area.bottom, screen, origin.x, origin.y, SRCCOPY);
    SelectObject(memory, before);
    BITMAPINFOHEADER header = {sizeof(header), area.right, area.bottom, 1, 32, BI_RGB};
    std::vector<BYTE> pixels(static_cast<size_t>(area.right) * area.bottom * 4);
    GetDIBits(memory, bitmap, 0, area.bottom, pixels.data(), reinterpret_cast<BITMAPINFO *>(&header), DIB_RGB_COLORS);
    BITMAPFILEHEADER file = {0x4D42, 0, 0, 0, sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER)};
    file.bfSize = file.bfOffBits + static_cast<DWORD>(pixels.size());
    FILE *output = nullptr;
    bool isOpen = _wfopen_s(&output, path, L"wb") == 0 && output != nullptr;
    if (isOpen) {
        fwrite(&file, sizeof(file), 1, output);
        fwrite(&header, sizeof(header), 1, output);
        fwrite(pixels.data(), pixels.size(), 1, output);
        fclose(output);
    }
    DeleteObject(bitmap);
    DeleteDC(memory);
    ReleaseDC(nullptr, screen);
    return isOpen;
}

int wmain(int count, wchar_t **arguments) {
    if (count < 3) {
        fwprintf(stderr, L"usage: PreviewCheck FILE PICTURE.bmp [SECONDS]\n");
        return 64;
    }
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    WNDCLASSW kind = {};
    kind.lpfnWndProc = DefWindowProcW;
    kind.lpszClassName = L"PreviewCheck";
    kind.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    RegisterClassW(&kind);
    HWND window = CreateWindowExW(WS_EX_TOPMOST, kind.lpszClassName, L"Preview check", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 60, 60, 900, 900,
                                  nullptr, nullptr, nullptr, nullptr);
    CLSID handlerID = {};
    CLSIDFromString(L"{370345AA-1809-4BB3-9B1F-F6FA574F91D8}", &handlerID);
    ComPtr<IPreviewHandler> handler;
    ComPtr<IInitializeWithStream> initializer;
    ComPtr<IStream> stream;
    RECT area = {};
    GetClientRect(window, &area);
    const wchar_t *step = L"creating the handler";
    HRESULT result = CoCreateInstance(handlerID, nullptr, CLSCTX_LOCAL_SERVER, IID_PPV_ARGS(&handler));
    if (SUCCEEDED(result)) {
        step = L"opening the file";
        result = SHCreateStreamOnFileEx(arguments[1], STGM_READ | STGM_SHARE_DENY_NONE, 0, FALSE, nullptr, &stream);
    }
    if (SUCCEEDED(result)) {
        step = L"handing over the file";
        result = handler.As(&initializer);
    }
    if (SUCCEEDED(result)) {
        result = initializer->Initialize(stream.Get(), STGM_READ);
    }
    if (SUCCEEDED(result)) {
        step = L"handing over the window";
        result = handler->SetWindow(window, &area);
    }
    if (SUCCEEDED(result)) {
        step = L"previewing";
        result = handler->DoPreview();
    }
    if (FAILED(result)) {
        fwprintf(stderr, L"%s failed: 0x%08X\n", step, static_cast<unsigned>(result));
        return 1;
    }
    ULONGLONG end = GetTickCount64() + (count > 3 ? _wtoi(arguments[3]) : 8) * 1000ULL;
    while (GetTickCount64() < end) {
        MSG event = {};
        while (PeekMessageW(&event, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&event);
            DispatchMessageW(&event);
        }
        MsgWaitForMultipleObjects(0, nullptr, FALSE, 50, QS_ALLINPUT);
    }
    bool isSaved = savePicture(window, arguments[2]);
    result = handler->Unload();
    wprintf(L"previewed, picture %s, unload 0x%08X\n", isSaved ? L"saved" : L"not saved", static_cast<unsigned>(result));
    return isSaved && SUCCEEDED(result) ? 0 : 1;
}
