// Preview/Windows/PreviewHandler.cpp
//
// Markdown files in Explorer's preview pane, drawn by RichText for the web (Preview/Web) in WebView2. Explorer hosts the
// handler in prevhost.exe at low integrity, hands it the file as a stream, and names the window to draw in. The page lies
// in the folder "page" beside this DLL. regsvr32 registers for the current user, so no administrator is needed.

#include "MarkdownPage.h"
#include <ocidl.h>
#include <propsys.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/module.h>

using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::InProc;
using Microsoft::WRL::Module;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;

namespace {

constexpr wchar_t handlerID[] = L"{370345AA-1809-4BB3-9B1F-F6FA574F91D8}";
constexpr wchar_t handlerName[] = L"MarkdownViewer Preview";
// Windows' own: the program that hosts preview handlers, and the kind of shell extension a preview handler is.
constexpr wchar_t previewHostAppID[] = L"{6d2b5079-2f0b-48dd-ab7f-97cec514d30b}";
constexpr wchar_t previewHandlerKind[] = L"{8895b1c6-b41f-4c1c-a562-0d564250836f}";
constexpr const wchar_t *extensions[] = {L".md", L".markdown"};

HMODULE thisModule = nullptr;

// Where WebView2 keeps its files. A program at low integrity may write under LocalLow only.
std::wstring dataFolder() {
    PWSTR known = nullptr;
    HRESULT result = SHGetKnownFolderPath(FOLDERID_LocalAppDataLow, KF_FLAG_DEFAULT, nullptr, &known);
    std::wstring folder = SUCCEEDED(result) ? std::wstring(known) + L"\\Abracode\\MarkdownViewer Preview" : std::wstring();
    CoTaskMemFree(known);
    return folder;
}

// Whether the page keeps a key while it has the focus. The host offers every key here first. Explorer would take Ctrl+C
// and Ctrl+F for its files; it gets the function keys, those with Alt, and the Ctrl keys the page and its find field do not use.
bool isPageKey(MSG const &key) {
    if (key.message == WM_SYSKEYDOWN || key.message == WM_SYSKEYUP || key.message == WM_SYSCHAR) {
        return false;
    }
    // The other messages carry characters, not key codes.
    if (key.message != WM_KEYDOWN && key.message != WM_KEYUP) {
        return true;
    }
    if (key.wParam >= VK_F1 && key.wParam <= VK_F24) {
        return false;
    }
    bool isLetter = key.wParam >= L'A' && key.wParam <= L'Z';
    return GetKeyState(VK_CONTROL) >= 0 || GetKeyState(VK_MENU) < 0 || !isLetter || wcschr(L"ACFGVXYZ", static_cast<wchar_t>(key.wParam)) != nullptr;
}

}  // namespace

class __declspec(uuid("370345AA-1809-4BB3-9B1F-F6FA574F91D8")) MarkdownPreviewHandler final
    : public RuntimeClass<RuntimeClassFlags<ClassicCom>, IPreviewHandler, IInitializeWithStream, IObjectWithSite, IOleWindow> {
public:
    // When Explorer goes away, COM releases the handler without Unload; the page's callbacks would keep it and WebView2.
    ~MarkdownPreviewHandler() {
        Unload();
    }

    // IInitializeWithStream
    IFACEMETHODIMP Initialize(IStream *file, DWORD) override {
        if (file == nullptr) {
            return E_INVALIDARG;
        }
        if (stream != nullptr) {
            return HRESULT_FROM_WIN32(ERROR_ALREADY_INITIALIZED);
        }
        stream = file;
        return S_OK;
    }

    // IPreviewHandler
    IFACEMETHODIMP SetWindow(HWND window, const RECT *area) override {
        if (window == nullptr || area == nullptr) {
            return S_OK;
        }
        parent = window;
        if (page != nullptr) {
            page->setParent(parent);
        }
        return SetRect(area);
    }

    IFACEMETHODIMP SetRect(const RECT *area) override {
        if (area == nullptr) {
            return E_INVALIDARG;
        }
        bounds = *area;
        if (page != nullptr) {
            page->setBounds(bounds);
        }
        return S_OK;
    }

    IFACEMETHODIMP DoPreview() override {
        if (parent == nullptr || stream == nullptr) {
            return E_FAIL;
        }
        if (page != nullptr) {
            return S_OK;
        }
        MarkdownFile file;
        HRESULT result = file.read(stream.Get());
        if (FAILED(result)) {
            return result;
        }
        page = std::make_shared<MarkdownPage>();
        page->show(std::move(file), parent, bounds, pageFolder(thisModule), dataFolder());
        return S_OK;
    }

    IFACEMETHODIMP Unload() override {
        if (page != nullptr) {
            page->close();
            page = nullptr;
        }
        stream = nullptr;
        return S_OK;
    }

    IFACEMETHODIMP SetFocus() override {
        return page != nullptr ? page->focus() : S_FALSE;
    }

    IFACEMETHODIMP QueryFocus(HWND *window) override {
        if (window == nullptr) {
            return E_INVALIDARG;
        }
        *window = GetFocus();
        return *window != nullptr ? S_OK : HRESULT_FROM_WIN32(GetLastError());
    }

    IFACEMETHODIMP TranslateAccelerator(MSG *key) override {
        if (key == nullptr) {
            return E_INVALIDARG;
        }
        if (isPageKey(*key)) {
            return page != nullptr && page->sendKey(*key) ? S_OK : S_FALSE;
        }
        ComPtr<IPreviewHandlerFrame> frame;
        if (site == nullptr || FAILED(site.As(&frame))) {
            return S_FALSE;
        }
        return frame->TranslateAccelerator(key);
    }

    // IObjectWithSite
    IFACEMETHODIMP SetSite(IUnknown *newSite) override {
        site = newSite;
        return S_OK;
    }

    IFACEMETHODIMP GetSite(REFIID kind, void **result) override {
        if (result == nullptr) {
            return E_POINTER;
        }
        *result = nullptr;
        return site != nullptr ? site->QueryInterface(kind, result) : E_FAIL;
    }

    // IOleWindow
    IFACEMETHODIMP GetWindow(HWND *window) override {
        if (window == nullptr) {
            return E_INVALIDARG;
        }
        *window = parent;
        return S_OK;
    }

    IFACEMETHODIMP ContextSensitiveHelp(BOOL) override {
        return E_NOTIMPL;
    }

private:
    ComPtr<IStream> stream;
    ComPtr<IUnknown> site;
    std::shared_ptr<MarkdownPage> page;
    HWND parent = nullptr;
    RECT bounds = {};
};

CoCreatableClass(MarkdownPreviewHandler);

// MARK: - Registration, for the current user

namespace {

constexpr wchar_t previewHandlersKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\PreviewHandlers";

std::wstring classKey() {
    return std::wstring(L"Software\\Classes\\CLSID\\") + handlerID;
}

std::wstring extensionKey(const wchar_t *extension) {
    return std::wstring(L"Software\\Classes\\") + extension + L"\\shellex\\" + previewHandlerKind;
}

LSTATUS setText(std::wstring const &key, const wchar_t *name, std::wstring const &value) {
    return RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), name, REG_SZ, value.c_str(),
                           static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

std::wstring textAt(std::wstring const &key, const wchar_t *name) {
    wchar_t value[256] = {};
    DWORD size = sizeof(value);
    LSTATUS status = RegGetValueW(HKEY_CURRENT_USER, key.c_str(), name, RRF_RT_REG_SZ, nullptr, value, &size);
    return status == ERROR_SUCCESS ? value : L"";
}

}  // namespace

STDAPI DllRegisterServer() {
    LSTATUS status = setText(classKey(), nullptr, handlerName);
    if (status == ERROR_SUCCESS) {
        status = setText(classKey(), L"AppID", previewHostAppID);
    }
    if (status == ERROR_SUCCESS) {
        status = setText(classKey() + L"\\InprocServer32", nullptr, modulePath(thisModule));
    }
    if (status == ERROR_SUCCESS) {
        status = setText(classKey() + L"\\InprocServer32", L"ThreadingModel", L"Apartment");
    }
    if (status == ERROR_SUCCESS) {
        status = setText(previewHandlersKey, handlerID, handlerName);
    }
    for (const wchar_t *extension : extensions) {
        // Another handler of this user comes back when this one is taken out.
        std::wstring previous = textAt(extensionKey(extension), nullptr);
        if (status == ERROR_SUCCESS && !previous.empty() && _wcsicmp(previous.c_str(), handlerID) != 0) {
            status = setText(classKey() + L"\\Previous", extension, previous);
        }
        if (status == ERROR_SUCCESS) {
            status = setText(extensionKey(extension), nullptr, handlerID);
        }
    }
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
    return HRESULT_FROM_WIN32(status);
}

STDAPI DllUnregisterServer() {
    for (const wchar_t *extension : extensions) {
        // Not what another program has registered since.
        if (_wcsicmp(textAt(extensionKey(extension), nullptr).c_str(), handlerID) != 0) {
            continue;
        }
        std::wstring previous = textAt(classKey() + L"\\Previous", extension);
        if (previous.empty()) {
            RegDeleteTreeW(HKEY_CURRENT_USER, extensionKey(extension).c_str());
        } else {
            setText(extensionKey(extension), nullptr, previous);
        }
    }
    RegDeleteKeyValueW(HKEY_CURRENT_USER, previewHandlersKey, handlerID);
    LSTATUS status = RegDeleteTreeW(HKEY_CURRENT_USER, classKey().c_str());
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
    return status == ERROR_FILE_NOT_FOUND ? S_OK : HRESULT_FROM_WIN32(status);
}

STDAPI DllGetClassObject(REFCLSID identifier, REFIID kind, void **result) {
    return Module<InProc>::GetModule().GetClassObject(identifier, kind, result);
}

STDAPI DllCanUnloadNow() {
    return Module<InProc>::GetModule().Terminate() ? S_OK : S_FALSE;
}

BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, void *) {
    if (reason == DLL_PROCESS_ATTACH) {
        thisModule = module;
        DisableThreadLibraryCalls(module);
    }
    return TRUE;
}
