// Preview/Windows/MarkdownPage.h
//
// A Markdown file in a window, drawn by RichText for the web (Preview/Web) in WebView2: what the preview handler and the
// viewer share. One object shows one file once.

#pragma once

#include <windows.h>
#include <objidl.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <wincrypt.h>
#include <wrl.h>
#include <algorithm>
#include <functional>
#include <memory>
#include <string>
#include <vector>
#include "WebView2.h"

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

// A name that no server has (.example is reserved), mapped to the page's folder.
inline constexpr wchar_t pageHost[] = L"markdown-preview.example";
inline constexpr wchar_t pageAddress[] = L"https://markdown-preview.example/Preview/Web/preview.html";

// The folder "page" beside a program or DLL.
inline std::wstring modulePath(HMODULE module) {
    std::wstring path(MAX_PATH, L'\0');
    for (;;) {
        DWORD length = GetModuleFileNameW(module, path.data(), static_cast<DWORD>(path.size()));
        if (length < path.size()) {
            path.resize(length);
            return path;
        }
        path.resize(path.size() * 2);
    }
}

inline std::wstring pageFolder(HMODULE module) {
    std::wstring path = modulePath(module);
    return path.substr(0, path.find_last_of(L'\\') + 1) + L"page";
}

struct MarkdownFile {
    // Bytes that are shown: all of it is laid out before it shows.
    static constexpr size_t sizeLimit = 2 * 1024 * 1024;

    std::vector<BYTE> bytes;
    // Whether the bytes are only the file's beginning.
    bool isCut = false;

    HRESULT read(IStream *stream) {
        // One more byte than is shown tells whether there is more.
        bytes.resize(sizeLimit + 1);
        size_t count = 0;
        while (count < bytes.size()) {
            ULONG received = 0;
            HRESULT result = stream->Read(bytes.data() + count, static_cast<ULONG>(bytes.size() - count), &received);
            if (FAILED(result)) {
                bytes.clear();
                return result;
            }
            if (received == 0) {
                break;
            }
            count += received;
        }
        isCut = count > sizeLimit;
        bytes.resize((std::min)(count, sizeLimit));
        return S_OK;
    }
};

inline std::wstring base64(std::vector<BYTE> const &bytes) {
    DWORD length = 0;
    constexpr DWORD format = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;
    if (bytes.empty() || !CryptBinaryToStringW(bytes.data(), static_cast<DWORD>(bytes.size()), format, nullptr, &length)) {
        return {};
    }
    std::wstring text(length, L'\0');
    if (!CryptBinaryToStringW(bytes.data(), static_cast<DWORD>(bytes.size()), format, text.data(), &length)) {
        return {};
    }
    text.resize(length);
    return text;
}

// A link opens in the program Windows has for it: web and mail addresses only.
inline void openLink(LPCWSTR address) {
    PARSEDURLW parsed = {sizeof(parsed)};
    if (FAILED(ParseURLW(address, &parsed))) {
        return;
    }
    if (parsed.nScheme == URL_SCHEME_HTTP || parsed.nScheme == URL_SCHEME_HTTPS || parsed.nScheme == URL_SCHEME_MAILTO) {
        ShellExecuteW(nullptr, L"open", address, nullptr, nullptr, SW_SHOWNORMAL);
    }
}

class MarkdownPage final : public std::enable_shared_from_this<MarkdownPage> {
public:
    // A key pressed in the page, before the page gets it; returns whether the program took it.
    std::function<bool(UINT key)> keyPressed;

    // `pageFiles` is the folder of the page's own files, `data` the one where WebView2 keeps its files.
    void show(MarkdownFile &&shown, HWND window, RECT const &area, std::wstring const &pageFiles, std::wstring const &data) {
        file = std::move(shown);
        parent = window;
        bounds = area;
        folder = pageFiles;
        std::shared_ptr<MarkdownPage> self = shared_from_this();
        HRESULT result = CreateCoreWebView2EnvironmentWithOptions(
            nullptr, data.c_str(), nullptr,
            Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
                [self](HRESULT status, ICoreWebView2Environment *environment) {
                    self->environmentCreated(status, environment);
                    return S_OK;
                }).Get());
        if (FAILED(result)) {
            showProblem(result);
        }
    }

    void setParent(HWND window) {
        parent = window;
        if (controller != nullptr) {
            controller->put_ParentWindow(parent);
        }
        if (message != nullptr) {
            SetParent(message, parent);
        }
    }

    void setBounds(RECT const &area) {
        bounds = area;
        if (controller != nullptr) {
            controller->put_Bounds(bounds);
        }
        if (message != nullptr) {
            MoveWindow(message, bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top, TRUE);
        }
    }

    HRESULT focus() {
        return controller != nullptr ? controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC) : S_FALSE;
    }

    // Gives the page a key message that came to this program instead of the browser. In Explorer's preview host, at low
    // integrity, Windows refuses the browser's window the focus, so it never gets a key itself.
    // Returns whether it could.
    bool sendKey(MSG const &event) {
        if (view == nullptr || (event.message != WM_KEYDOWN && event.message != WM_KEYUP)) {
            return false;
        }
        UINT code = static_cast<UINT>(event.wParam);
        bool isDown = event.message == WM_KEYDOWN;
        bool hasShift = GetKeyState(VK_SHIFT) < 0;
        bool hasControl = GetKeyState(VK_CONTROL) < 0;
        bool hasAlt = GetKeyState(VK_MENU) < 0;
        // The right Alt key of many keyboards is Control and Alt together, and types a character.
        bool isTyping = hasControl == hasAlt;
        std::wstring text = isDown && isTyping ? typedText(event) : L"";
        std::wstring key = keyName(code);
        if (key.empty()) {
            // Alt, Caps Lock, the menu key and an input method's keys have no character: no "\u0000".
            wchar_t character = static_cast<wchar_t>(MapVirtualKeyW(code, MAPVK_VK_TO_CHAR));
            key = !text.empty() ? text : character != 0 ? std::wstring(1, static_cast<wchar_t>(towlower(character))) : L"Unidentified";
        }
        int modifiers = (isTyping ? 0 : (hasAlt ? 1 : 0) | (hasControl ? 2 : 0)) | (hasShift ? 8 : 0);
        std::wstring command = isDown && hasControl && !hasAlt ? editingCommand(code, hasShift) : L"";
        std::wstring values = L"{\"type\":\"" + std::wstring(isDown ? (text.empty() ? L"rawKeyDown" : L"keyDown") : L"keyUp") +
                              L"\",\"windowsVirtualKeyCode\":" + std::to_wstring(code) + L",\"modifiers\":" + std::to_wstring(modifiers) +
                              L",\"key\":" + quoted(key);
        if (!text.empty()) {
            values += L",\"text\":" + quoted(text);
        }
        if (!command.empty()) {
            values += L",\"commands\":[" + quoted(command) + L"]";
        }
        if (isDown && (event.lParam & (1 << 30)) != 0) {
            values += L",\"autoRepeat\":true";
        }
        if (!hasFocusEmulation) {
            // Without the focus the page would show no caret and take no text.
            hasFocusEmulation = true;
            view->CallDevToolsProtocolMethod(L"Emulation.setFocusEmulationEnabled", L"{\"enabled\":true}", nullptr);
        }
        return SUCCEEDED(view->CallDevToolsProtocolMethod(L"Input.dispatchKeyEvent", (values + L"}").c_str(), nullptr));
    }

    // Must be called: WebView2's callbacks keep this object until then.
    void close() {
        isClosed = true;
        if (controller != nullptr) {
            controller->Close();
        }
        controller = nullptr;
        view = nullptr;
        if (message != nullptr) {
            DestroyWindow(message);
            message = nullptr;
        }
        file = {};
    }

private:
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> view;
    MarkdownFile file;
    std::wstring folder;
    bool isShown = false;
    bool isClosed = false;
    bool hasFocusEmulation = false;
    HWND parent = nullptr;
    // Says why there is no preview.
    HWND message = nullptr;
    RECT bounds = {};

    static std::wstring typedText(MSG const &event) {
        BYTE state[256] = {};
        wchar_t text[8] = {};
        if (!GetKeyboardState(state)) {
            return {};
        }
        int count = ToUnicode(static_cast<UINT>(event.wParam), (event.lParam >> 16) & 0xFF, state, text, ARRAYSIZE(text), 0);
        if (count <= 0 || (text[0] < L' ' && text[0] != L'\r')) {
            return {};
        }
        return std::wstring(text, static_cast<size_t>(count));
    }

    // The names web pages know keys without a character by.
    static std::wstring keyName(UINT code) {
        switch (code) {
        case VK_BACK: return L"Backspace";
        case VK_TAB: return L"Tab";
        case VK_RETURN: return L"Enter";
        case VK_ESCAPE: return L"Escape";
        case VK_PRIOR: return L"PageUp";
        case VK_NEXT: return L"PageDown";
        case VK_END: return L"End";
        case VK_HOME: return L"Home";
        case VK_LEFT: return L"ArrowLeft";
        case VK_UP: return L"ArrowUp";
        case VK_RIGHT: return L"ArrowRight";
        case VK_DOWN: return L"ArrowDown";
        case VK_INSERT: return L"Insert";
        case VK_DELETE: return L"Delete";
        case VK_SHIFT: return L"Shift";
        case VK_CONTROL: return L"Control";
        case VK_MENU: return L"Alt";
        default: return {};
        }
    }

    static std::wstring editingCommand(UINT code, bool hasShift) {
        switch (code) {
        case L'A': return L"selectAll";
        case L'C': case VK_INSERT: return L"copy";
        case L'V': return L"paste";
        case L'X': return L"cut";
        case L'Y': return L"redo";
        case L'Z': return hasShift ? L"redo" : L"undo";
        default: return {};
        }
    }

    // A JSON string, every character by its number.
    static std::wstring quoted(std::wstring const &text) {
        std::wstring result = L"\"";
        for (wchar_t character : text) {
            wchar_t number[8] = {};
            swprintf_s(number, L"\\u%04x", static_cast<unsigned>(character));
            result += number;
        }
        return result + L"\"";
    }

    void environmentCreated(HRESULT status, ICoreWebView2Environment *environment) {
        if (isClosed) {
            return;
        }
        if (SUCCEEDED(status) && environment != nullptr) {
            std::shared_ptr<MarkdownPage> self = shared_from_this();
            status = environment->CreateCoreWebView2Controller(
                parent, Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                            [self](HRESULT outcome, ICoreWebView2Controller *created) {
                                self->controllerCreated(outcome, created);
                                return S_OK;
                            }).Get());
        }
        if (FAILED(status)) {
            showProblem(status);
        }
    }

    void controllerCreated(HRESULT status, ICoreWebView2Controller *created) {
        if (isClosed) {
            if (created != nullptr) {
                created->Close();
            }
            return;
        }
        if (SUCCEEDED(status)) {
            controller = created;
            // The window may have changed meanwhile.
            controller->put_ParentWindow(parent);
            status = controller->get_CoreWebView2(&view);
        }
        if (SUCCEEDED(status)) {
            status = prepare();
        }
        if (FAILED(status)) {
            showProblem(status);
        }
    }

    // Every limit must be in place before the page loads, so a step that fails ends the preview.
    HRESULT prepare() {
        ComPtr<ICoreWebView2Settings> settings;
        HRESULT result = view->get_Settings(&settings);
        if (FAILED(result)) {
            return result;
        }
        settings->put_AreDevToolsEnabled(FALSE);
        settings->put_AreHostObjectsAllowed(FALSE);
        settings->put_AreDefaultScriptDialogsEnabled(FALSE);
        settings->put_IsStatusBarEnabled(FALSE);
        ComPtr<ICoreWebView2Settings3> keySettings;
        if (SUCCEEDED(settings.As(&keySettings))) {
            // Reload, print and the browser's own find; the page has a find bar.
            keySettings->put_AreBrowserAcceleratorKeysEnabled(FALSE);
        }
        ComPtr<ICoreWebView2Settings8> reputationSettings;
        if (SUCCEEDED(settings.As(&reputationSettings))) {
            // SmartScreen would ask a server about addresses.
            reputationSettings->put_IsReputationCheckingRequired(FALSE);
        }
        ComPtr<ICoreWebView2_3> mapping;
        result = view.As(&mapping);
        if (SUCCEEDED(result)) {
            result = mapping->SetVirtualHostNameToFolderMapping(pageHost, folder.c_str(),
                                                                COREWEBVIEW2_HOST_RESOURCE_ACCESS_KIND_DENY_CORS);
        }
        if (SUCCEEDED(result)) {
            result = addHandlers();
        }
        if (SUCCEEDED(result)) {
            controller->put_Bounds(bounds);
            result = view->Navigate(pageAddress);
        }
        return result;
    }

    HRESULT addHandlers() {
        EventRegistrationToken token = {};
        // The page itself loads here; a link opens in the browser, and nothing else goes anywhere.
        HRESULT result = view->add_NavigationStarting(
            Callback<ICoreWebView2NavigationStartingEventHandler>([](ICoreWebView2 *, ICoreWebView2NavigationStartingEventArgs *event) {
                LPWSTR address = nullptr;
                if (FAILED(event->get_Uri(&address)) || address == nullptr) {
                    return event->put_Cancel(TRUE);
                }
                if (wcscmp(address, pageAddress) != 0) {
                    event->put_Cancel(TRUE);
                    BOOL isUserInitiated = FALSE;
                    event->get_IsUserInitiated(&isUserInitiated);
                    if (isUserInitiated) {
                        openLink(address);
                    }
                }
                CoTaskMemFree(address);
                return S_OK;
            }).Get(), &token);
        if (FAILED(result)) {
            return result;
        }
        result = view->add_NewWindowRequested(
            Callback<ICoreWebView2NewWindowRequestedEventHandler>([](ICoreWebView2 *, ICoreWebView2NewWindowRequestedEventArgs *event) {
                event->put_Handled(TRUE);
                LPWSTR address = nullptr;
                BOOL isUserInitiated = FALSE;
                event->get_IsUserInitiated(&isUserInitiated);
                if (isUserInitiated && SUCCEEDED(event->get_Uri(&address)) && address != nullptr) {
                    openLink(address);
                }
                CoTaskMemFree(address);
                return S_OK;
            }).Get(), &token);
        if (FAILED(result)) {
            return result;
        }
        // Alt and a click on a link downloads it without a navigation; no file is written.
        ComPtr<ICoreWebView2_4> downloads;
        result = view.As(&downloads);
        if (SUCCEEDED(result)) {
            result = downloads->add_DownloadStarting(
                Callback<ICoreWebView2DownloadStartingEventHandler>([](ICoreWebView2 *, ICoreWebView2DownloadStartingEventArgs *event) {
                    return event->put_Cancel(TRUE);
                }).Get(), &token);
        }
        if (FAILED(result)) {
            return result;
        }
        ComPtr<ICoreWebView2_11> menus;
        if (SUCCEEDED(view.As(&menus))) {
            menus->add_ContextMenuRequested(
                Callback<ICoreWebView2ContextMenuRequestedEventHandler>([](ICoreWebView2 *, ICoreWebView2ContextMenuRequestedEventArgs *event) {
                    return keepCopyItems(event);
                }).Get(), &token);
        } else {
            ComPtr<ICoreWebView2Settings> settings;
            if (SUCCEEDED(view->get_Settings(&settings))) {
                settings->put_AreDefaultContextMenusEnabled(FALSE);
            }
        }
        if (keyPressed) {
            std::shared_ptr<MarkdownPage> owner = shared_from_this();
            result = controller->add_AcceleratorKeyPressed(
                Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
                    [owner](ICoreWebView2Controller *, ICoreWebView2AcceleratorKeyPressedEventArgs *event) {
                        COREWEBVIEW2_KEY_EVENT_KIND kind = COREWEBVIEW2_KEY_EVENT_KIND_KEY_UP;
                        UINT key = 0;
                        event->get_KeyEventKind(&kind);
                        event->get_VirtualKey(&key);
                        if (kind == COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN && owner->keyPressed(key)) {
                            event->put_Handled(TRUE);
                        }
                        return S_OK;
                    }).Get(), &token);
            if (FAILED(result)) {
                return result;
            }
        }
        // The page's one message: it was clicked. In Explorer the keyboard focus would stay in the list of files.
        std::shared_ptr<MarkdownPage> clicked = shared_from_this();
        result = view->add_WebMessageReceived(
            Callback<ICoreWebView2WebMessageReceivedEventHandler>([clicked](ICoreWebView2 *, ICoreWebView2WebMessageReceivedEventArgs *) {
                clicked->focus();
                return S_OK;
            }).Get(), &token);
        if (FAILED(result)) {
            return result;
        }
        // The page sets this title once its scripts have run.
        std::shared_ptr<MarkdownPage> self = shared_from_this();
        return view->add_DocumentTitleChanged(
            Callback<ICoreWebView2DocumentTitleChangedEventHandler>([self](ICoreWebView2 *sender, IUnknown *) {
                LPWSTR title = nullptr;
                if (!self->isClosed && SUCCEEDED(sender->get_DocumentTitle(&title)) && title != nullptr &&
                    wcscmp(title, L"Markdown") == 0) {
                    self->showText();
                }
                CoTaskMemFree(title);
                return S_OK;
            }).Get(), &token);
    }

    // Copy and Copy Link only: Reload would leave the page empty, and Save Link As would fetch from the web.
    static HRESULT keepCopyItems(ICoreWebView2ContextMenuRequestedEventArgs *event) {
        ComPtr<ICoreWebView2ContextMenuItemCollection> items;
        UINT32 count = 0;
        if (FAILED(event->get_MenuItems(&items)) || FAILED(items->get_Count(&count))) {
            return event->put_Handled(TRUE);
        }
        UINT32 kept = 0;
        while (count > 0) {
            --count;
            ComPtr<ICoreWebView2ContextMenuItem> item;
            LPWSTR name = nullptr;
            bool isCopy = SUCCEEDED(items->GetValueAtIndex(count, &item)) && SUCCEEDED(item->get_Name(&name)) && name != nullptr &&
                          (wcscmp(name, L"copy") == 0 || wcscmp(name, L"copyLinkLocation") == 0);
            CoTaskMemFree(name);
            if (isCopy) {
                ++kept;
            } else {
                items->RemoveValueAtIndex(count);
            }
        }
        return kept == 0 ? event->put_Handled(TRUE) : S_OK;
    }

    void showText() {
        if (isShown) {
            return;
        }
        // Base64 needs no quoting. The page may read no other file, so it gets no address for images beside this one.
        std::wstring script = L"markdownPreview.show(\"" + base64(file.bytes) + L"\", \"\", " + (file.isCut ? L"true" : L"false") + L")";
        file = {};
        isShown = true;
        view->ExecuteScript(script.c_str(), nullptr);
        // Only where the window around the page has the focus: selecting a file in Explorer must leave it in the list.
        if (GetFocus() == parent) {
            focus();
        }
    }

    void showProblem(HRESULT status) {
        std::wstring text = status == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)
            ? L"This preview needs the Microsoft Edge WebView2 Runtime."
            : L"The preview could not start (error " + hexadecimal(status) + L").";
        if (message != nullptr) {
            DestroyWindow(message);
        }
        message = CreateWindowExW(0, L"STATIC", text.c_str(), WS_CHILD | WS_VISIBLE | SS_CENTER | SS_CENTERIMAGE, bounds.left, bounds.top,
                                  bounds.right - bounds.left, bounds.bottom - bounds.top, parent, nullptr, nullptr, nullptr);
        SendMessageW(message, WM_SETFONT, reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)), TRUE);
    }

    static std::wstring hexadecimal(HRESULT status) {
        wchar_t text[16] = {};
        swprintf_s(text, L"0x%08X", static_cast<unsigned>(status));
        return text;
    }
};
