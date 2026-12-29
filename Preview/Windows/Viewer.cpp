// Preview/Windows/Viewer.cpp
//
// MarkdownViewer: a Markdown file in a window of its own, with the page the preview shows.
// Usage: MarkdownViewer [FILE]

#include "MarkdownPage.h"
#include <commdlg.h>
#include <dwmapi.h>
#include <shlobj.h>

namespace {

constexpr wchar_t programName[] = L"MarkdownViewer";
constexpr UINT openCommand = 1;
constexpr UINT closeCommand = 2;

std::shared_ptr<MarkdownPage> page;

std::wstring dataFolder() {
    PWSTR known = nullptr;
    HRESULT result = SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &known);
    std::wstring folder = SUCCEEDED(result) ? std::wstring(known) + L"\\Abracode\\MarkdownViewer" : std::wstring();
    CoTaskMemFree(known);
    return folder;
}

// The title bar in the mode of the apps, which the page follows by itself.
void followColorMode(HWND window) {
    DWORD isLight = 1;
    DWORD size = sizeof(isLight);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme",
                 RRF_RT_REG_DWORD, nullptr, &isLight, &size);
    BOOL isDark = isLight == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &isDark, sizeof(isDark));
}

bool handleKey(HWND window, UINT key) {
    if (GetKeyState(VK_CONTROL) >= 0 || GetKeyState(VK_MENU) < 0 || GetKeyState(VK_SHIFT) < 0 || (key != L'O' && key != L'W')) {
        return false;
    }
    // Later: a dialog or the end of the page must not come inside the page's own event.
    PostMessageW(window, WM_COMMAND, key == L'O' ? openCommand : closeCommand, 0);
    return true;
}

void showFile(HWND window, std::wstring const &path) {
    ComPtr<IStream> stream;
    MarkdownFile file;
    HRESULT result = SHCreateStreamOnFileEx(path.c_str(), STGM_READ | STGM_SHARE_DENY_NONE, 0, FALSE, nullptr, &stream);
    if (SUCCEEDED(result)) {
        result = file.read(stream.Get());
    }
    if (FAILED(result)) {
        wchar_t reason[512] = {};
        FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, nullptr, static_cast<DWORD>(result), 0, reason,
                       ARRAYSIZE(reason), nullptr);
        MessageBoxW(window, (L"Cannot open " + path + L".\n" + reason).c_str(), programName, MB_OK | MB_ICONWARNING);
        return;
    }
    SetWindowTextW(window, (std::wstring(PathFindFileNameW(path.c_str())) + L" - " + programName).c_str());
    RECT area = {};
    GetClientRect(window, &area);
    page = std::make_shared<MarkdownPage>();
    page->keyPressed = [window](UINT key) { return handleKey(window, key); };
    page->show(std::move(file), window, area, pageFolder(nullptr), dataFolder());
}

void chooseFile(HWND window) {
    std::vector<wchar_t> path(32768, L'\0');
    OPENFILENAMEW dialog = {sizeof(dialog)};
    dialog.hwndOwner = window;
    dialog.lpstrFilter = L"Markdown (*.md, *.markdown)\0*.md;*.markdown\0All files\0*.*\0";
    dialog.lpstrFile = path.data();
    dialog.nMaxFile = static_cast<DWORD>(path.size());
    dialog.Flags = OFN_FILEMUSTEXIST | OFN_HIDEREADONLY | OFN_NOCHANGEDIR;
    if (!GetOpenFileNameW(&dialog)) {
        return;
    }
    if (page == nullptr) {
        showFile(window, path.data());
        return;
    }
    // A window shows one file: another one gets its own.
    std::wstring argument = L"\"" + std::wstring(path.data()) + L"\"";
    ShellExecuteW(window, L"open", modulePath(nullptr).c_str(), argument.c_str(), nullptr, SW_SHOWNORMAL);
}

LRESULT CALLBACK handleMessage(HWND window, UINT message, WPARAM first, LPARAM second) {
    switch (message) {
    case WM_SIZE:
        if (page != nullptr && first != SIZE_MINIMIZED) {
            page->setBounds({0, 0, LOWORD(second), HIWORD(second)});
        }
        return 0;
    case WM_SETFOCUS:
        if (page != nullptr) {
            page->focus();
        }
        return 0;
    case WM_KEYDOWN:
        // The keys of a window without a page; the page reports its own.
        handleKey(window, static_cast<UINT>(first));
        return 0;
    case WM_DPICHANGED: {
        const RECT *area = reinterpret_cast<const RECT *>(second);
        SetWindowPos(window, nullptr, area->left, area->top, area->right - area->left, area->bottom - area->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        return 0;
    }
    case WM_SETTINGCHANGE:
        followColorMode(window);
        break;
    case WM_COMMAND:
        if (LOWORD(first) == openCommand) {
            chooseFile(window);
            return 0;
        }
        if (LOWORD(first) == closeCommand) {
            DestroyWindow(window);
            return 0;
        }
        break;
    case WM_DESTROY:
        if (page != nullptr) {
            page->close();
            page = nullptr;
        }
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(window, message, first, second);
}

}  // namespace

int WINAPI wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE, _In_ LPWSTR, _In_ int show) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HRESULT started = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(started)) {
        return 1;
    }
    WNDCLASSW kind = {};
    kind.lpfnWndProc = handleMessage;
    kind.hInstance = instance;
    kind.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    // Of Viewer.rc.
    kind.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(1));
    kind.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    kind.lpszClassName = L"MarkdownViewer";
    RegisterClassW(&kind);
    HMENU fileMenu = CreatePopupMenu();
    AppendMenuW(fileMenu, MF_STRING, openCommand, L"&Open...\tCtrl+O");
    AppendMenuW(fileMenu, MF_STRING, closeCommand, L"&Close\tCtrl+W");
    HMENU menus = CreateMenu();
    AppendMenuW(menus, MF_POPUP, reinterpret_cast<UINT_PTR>(fileMenu), L"&File");
    HWND window = CreateWindowExW(0, kind.lpszClassName, programName, WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT,
                                  CW_USEDEFAULT, nullptr, menus, instance, nullptr);
    if (window == nullptr) {
        return 1;
    }
    UINT dpi = GetDpiForWindow(window);
    SetWindowPos(window, nullptr, 0, 0, MulDiv(800, dpi, 96), MulDiv(860, dpi, 96), SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    followColorMode(window);
    ShowWindow(window, show);

    int count = 0;
    LPWSTR *arguments = CommandLineToArgvW(GetCommandLineW(), &count);
    if (arguments != nullptr && count > 1) {
        showFile(window, arguments[1]);
    }
    LocalFree(arguments);
    MSG event = {};
    while (GetMessageW(&event, nullptr, 0, 0) > 0) {
        TranslateMessage(&event);
        DispatchMessageW(&event);
    }
    CoUninitialize();
    return 0;
}
