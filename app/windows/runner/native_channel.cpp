#include "native_channel.h"

#include <dxgi.h>
#include <flutter/standard_method_codec.h>
#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <vector>

#include "resource.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

namespace {

constexpr wchar_t kKey[] = L"Software\\Claquete";
constexpr wchar_t kRun[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";

std::wstring Wide(const std::string& s) {
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::string Utf8(const wchar_t* w) {
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string s(n - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
  return s;
}

std::wstring Text(const EncodableMap& args, const char* name) {
  const auto it = args.find(EncodableValue(name));
  if (it == args.end()) return std::wstring();
  const auto* s = std::get_if<std::string>(&it->second);
  return s ? Wide(*s) : std::wstring();
}

int Number(const EncodableMap& args, const char* name) {
  const auto it = args.find(EncodableValue(name));
  const auto* n = it == args.end() ? nullptr : std::get_if<int32_t>(&it->second);
  return n ? *n : -1;
}

struct Cores {
  int fast = 0, all = 0, logical = 0;
};

Cores CountCores() {
  Cores out;
  DWORD size = 0;
  ::GetLogicalProcessorInformationEx(RelationProcessorCore, nullptr, &size);
  std::vector<char> data(size);
  auto* first = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX*>(data.data());
  if (size == 0 || !::GetLogicalProcessorInformationEx(RelationProcessorCore, first, &size)) return Cores{1, 1, 1};
  // Em processadores com núcleos de desempenho e de economia, só os de desempenho ajudam no cálculo.
  BYTE best = 0;
  for (DWORD at = 0; at < size;) {
    auto* p = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX*>(data.data() + at);
    if (p->Processor.EfficiencyClass > best) best = p->Processor.EfficiencyClass;
    at += p->Size;
  }
  for (DWORD at = 0; at < size;) {
    auto* p = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX*>(data.data() + at);
    if (p->Processor.EfficiencyClass == best) out.fast++;
    out.all++;
    for (WORD g = 0; g < p->Processor.GroupCount; g++) {
      for (KAFFINITY m = p->Processor.GroupMask[g].Mask; m; m &= m - 1) out.logical++;
    }
    at += p->Size;
  }
  if (out.fast < 1) out.fast = 1;
  return out;
}

std::string RegistryText(const wchar_t* key, const wchar_t* name) {
  wchar_t text[256] = {};
  DWORD size = sizeof(text);
  ::RegGetValueW(HKEY_LOCAL_MACHINE, key, name, RRF_RT_REG_SZ, nullptr, text, &size);
  return Utf8(text);
}

// As placas que o Windows conhece, com ou sem suporte a Vulkan.
EncodableList Cards() {
  EncodableList list;
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return list;
  std::vector<LUID> seen;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, adapter.ReleaseAndGetAddressOf()) == S_OK; i++) {
    DXGI_ADAPTER_DESC1 d = {};
    if (FAILED(adapter->GetDesc1(&d)) || (d.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) continue;
    bool repeated = false;
    for (const LUID& l : seen) repeated |= l.LowPart == d.AdapterLuid.LowPart && l.HighPart == d.AdapterLuid.HighPart;
    if (repeated) continue;
    seen.push_back(d.AdapterLuid);
    LARGE_INTEGER v = {};
    std::string driver;
    if (SUCCEEDED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &v))) {
      driver = std::to_string(HIWORD(v.HighPart)) + "." + std::to_string(LOWORD(v.HighPart)) + "." + std::to_string(HIWORD(v.LowPart)) + "." + std::to_string(LOWORD(v.LowPart));
    }
    list.push_back(EncodableValue(EncodableMap{{EncodableValue("name"), EncodableValue(Utf8(d.Description))}, {EncodableValue("vramMb"), EncodableValue(static_cast<int>(d.DedicatedVideoMemory / 1048576))}, {EncodableValue("driver"), EncodableValue(driver)}}));
  }
  return list;
}

EncodableMap DeviceInfo(const std::wstring& folder) {
  MEMORYSTATUSEX memory = {};
  memory.dwLength = sizeof(memory);
  ::GlobalMemoryStatusEx(&memory);
  ULARGE_INTEGER free = {};
  ::GetDiskFreeSpaceExW(folder.empty() ? nullptr : folder.c_str(), &free, nullptr, nullptr);
  wchar_t name[256] = {};
  DWORD size = 256;
  ::GetComputerNameExW(ComputerNameDnsHostname, name, &size);
  constexpr wchar_t version[] = L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
  const std::string build = RegistryText(version, L"CurrentBuildNumber");
  const Cores cores = CountCores();
  std::string features;
  for (const auto& [id, label] : {std::pair<DWORD, const char*>{39, "AVX"}, {40, "AVX2"}, {41, "AVX-512"}}) {
    if (::IsProcessorFeaturePresent(id)) features += (features.empty() ? "" : ", ") + std::string(label);
  }
  return EncodableMap{
      {EncodableValue("name"), EncodableValue(Utf8(name))},
      {EncodableValue("system"), EncodableValue("Windows " + std::string(::atoi(build.c_str()) >= 22000 ? "11" : "10") + " " + RegistryText(version, L"DisplayVersion") + " (" + build + ")")},
      {EncodableValue("cpu"), EncodableValue(RegistryText(L"HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", L"ProcessorNameString"))},
      {EncodableValue("features"), EncodableValue(features)},
      {EncodableValue("ramMb"), EncodableValue(static_cast<int>(memory.ullTotalPhys / 1048576))},
      {EncodableValue("ramFreeMb"), EncodableValue(static_cast<int>(memory.ullAvailPhys / 1048576))},
      {EncodableValue("freeMb"), EncodableValue(static_cast<int>(free.QuadPart / 1048576))},
      {EncodableValue("fast"), EncodableValue(cores.fast)},
      {EncodableValue("cores"), EncodableValue(cores.all)},
      {EncodableValue("logical"), EncodableValue(cores.logical)},
      {EncodableValue("cards"), EncodableValue(Cards())},
  };
}

// Escolher uma pasta, um arquivo ou onde salvar. Vazio quando a pessoa cancela.
enum class Choose { kFolder, kSave, kOpen };
std::string Pick(HWND owner, Choose mode, const std::wstring& title, const std::wstring& name, const std::wstring& label, const std::wstring& pattern) {
  ComPtr<IFileDialog> dialog;
  if (FAILED(::CoCreateInstance(mode == Choose::kSave ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return std::string();
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_FORCEFILESYSTEM | (mode == Choose::kFolder ? FOS_PICKFOLDERS : mode == Choose::kSave ? FOS_OVERWRITEPROMPT : FOS_FILEMUSTEXIST));
  if (!title.empty()) dialog->SetTitle(title.c_str());
  if (mode != Choose::kFolder) {
    COMDLG_FILTERSPEC filter = {label.c_str(), pattern.c_str()};
    dialog->SetFileTypes(1, &filter);
    if (mode == Choose::kSave) dialog->SetDefaultExtension(pattern.substr(2).c_str());
    dialog->SetFileName(name.c_str());
  }
  if (FAILED(dialog->Show(owner))) return std::string();
  ComPtr<IShellItem> item;
  PWSTR path = nullptr;
  if (FAILED(dialog->GetResult(&item)) || FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) return std::string();
  const std::string chosen = Utf8(path);
  ::CoTaskMemFree(path);
  return chosen;
}

}  // namespace

NativeChannel::NativeChannel(flutter::BinaryMessenger* messenger, HWND window) : window_(window) {
  // Os motores rodam como processos separados e terminam junto com o aplicativo, mesmo se ele travar.
  job_ = ::CreateJobObjectW(nullptr, nullptr);
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  ::SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "claquete/native", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) { Handle(call, std::move(result)); });
}

NativeChannel::~NativeChannel() {
  hidden_ = false;
  ClearNotice();
  if (timer_) ::CloseHandle(timer_);
  ::SetThreadExecutionState(ES_CONTINUOUS);
  if (job_) ::CloseHandle(job_);
}

void NativeChannel::Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  static const EncodableMap none;
  const auto* given = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
  const EncodableMap& args = given ? *given : none;
  const std::string& method = call.method_name();

  if (method == "device") {
    result->Success(EncodableValue(DeviceInfo(Text(args, "path"))));
  } else if (method == "downloads") {
    PWSTR path = nullptr;
    const HRESULT ok = ::SHGetKnownFolderPath(FOLDERID_Downloads, 0, nullptr, &path);
    const std::string folder = SUCCEEDED(ok) ? Utf8(path) : std::string();
    ::CoTaskMemFree(path);
    result->Success(EncodableValue(folder));
  } else if (method == "pickFolder") {
    result->Success(EncodableValue(Pick(window_, Choose::kFolder, Text(args, "title"), L"", L"", L"")));
  } else if (method == "pickSave") {
    result->Success(EncodableValue(Pick(window_, Choose::kSave, L"", Text(args, "name"), L"Vídeo MP4", L"*.mp4")));
  } else if (method == "pickOpen") {
    result->Success(EncodableValue(Pick(window_, Choose::kOpen, Text(args, "title"), L"", Text(args, "label"), Text(args, "pattern"))));
  } else if (method == "startup") {  // abrir junto com o Windows; sem "on", só consulta
    const int on = Number(args, "on");
    if (on == 1) {
      wchar_t exe[MAX_PATH] = {};
      ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
      const std::wstring command = L"\"" + std::wstring(exe) + L"\" --segundo-plano";
      ::RegSetKeyValueW(HKEY_CURRENT_USER, kRun, L"Claquete", REG_SZ, command.c_str(), static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
    } else if (on == 0) {
      ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRun, L"Claquete");
    }
    result->Success(EncodableValue(::RegGetValueW(HKEY_CURRENT_USER, kRun, L"Claquete", RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS));
  } else if (method == "schedule") {  // próximo vídeo do calendário: mantém o aplicativo vivo e acorda o computador
    const auto it = args.find(EncodableValue("at"));
    const auto* at = it == args.end() ? nullptr : std::get_if<int64_t>(&it->second);
    keep_alive_ = Number(args, "keep") == 1;
    WakeAt(at ? *at : 0);
    result->Success();
  } else if (method == "reveal") {
    const std::wstring path = Text(args, "path");
    if (PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(path.c_str())) {
      ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
      ::ILFree(item);
    }
    result->Success();
  } else if (method == "openFolder") {
    ::ShellExecuteW(window_, L"explore", Text(args, "path").c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    result->Success();
  } else if (method == "openUrl") {
    const std::wstring url = Text(args, "url");
    if (url.rfind(L"https://", 0) != 0) return result->Error("falha", "Endereço não permitido");
    ::ShellExecuteW(window_, L"open", url.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    result->Success();
  } else if (method == "guard") {
    if (HANDLE child = ::OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE | PROCESS_SET_INFORMATION, FALSE, static_cast<DWORD>(Number(args, "pid")))) {
      ::AssignProcessToJobObject(job_, child);
      ::SetPriorityClass(child, BELOW_NORMAL_PRIORITY_CLASS);  // o resto do computador continua respondendo
      ::CloseHandle(child);
    }
    result->Success();
  } else if (method == "working") {
    ::SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED);  // o computador não dorme no meio do trabalho
    working_ = true;
    Progress(Number(args, "percent"));
    result->Success();
  } else if (method == "idle") {
    ::SetThreadExecutionState(ES_CONTINUOUS);
    working_ = false;
    Progress(-2);
    result->Success();
  } else if (method == "finished") {
    if (hidden_ || ::GetForegroundWindow() != window_) Notice(Text(args, "title"), Text(args, "text"));
    result->Success();
  } else {
    result->NotImplemented();
  }
}

// Andamento no botão da barra de tarefas. -1: sem previsão; -2: nada acontecendo.
void NativeChannel::Progress(int percent) {
  ComPtr<ITaskbarList3> bar;
  if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&bar)))) return;
  if (percent < 0) {
    bar->SetProgressState(window_, percent == -1 ? TBPF_INDETERMINATE : TBPF_NOPROGRESS);
  } else {
    bar->SetProgressState(window_, TBPF_NORMAL);
    bar->SetProgressValue(window_, static_cast<ULONGLONG>(percent), 100);
  }
}

// Um ícone só ao lado do relógio, para os avisos e para quando a janela está escondida.
void NativeChannel::Notice(const std::wstring& title, const std::wstring& text) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = 1;
  data.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE | (title.empty() ? 0 : NIF_INFO);
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  ::wcsncpy_s(data.szTip, L"Claquete", _TRUNCATE);
  ::wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  ::wcsncpy_s(data.szInfo, text.c_str(), _TRUNCATE);
  notice_ = ::Shell_NotifyIconW(notice_ ? NIM_MODIFY : NIM_ADD, &data) != FALSE;
  if (hidden_ || title.empty()) return;
  FLASHWINFO flash = {sizeof(flash), window_, FLASHW_TRAY | FLASHW_TIMERNOFG, 3, 0};
  ::FlashWindowEx(&flash);
}

bool NativeChannel::MayClose() const {
  return !working_ || ::MessageBoxW(window_, L"O Claquete ainda est\u00E1 trabalhando. Se fechar agora, a cena em cria\u00E7\u00E3o se perde; as cenas prontas e os downloads continuam depois.\n\nFechar mesmo assim?", L"Claquete", MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2) == IDYES;
}

void NativeChannel::ClearNotice() {
  if (!notice_ || hidden_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = 1;
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  notice_ = false;
}

void NativeChannel::Hide(bool explain) {
  hidden_ = true;
  ::ShowWindow(window_, SW_HIDE);
  if (explain) {
    Notice(L"O Claquete continua aqui", L"Ele vai criar os vídeos do calendário. Para sair, clique no ícone com o botão direito.");
  } else {
    Notice(L"", L"");
  }
}

void NativeChannel::ShowMain() {
  hidden_ = false;
  ::ShowWindow(window_, ::IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window_);
  ClearNotice();
}

void NativeChannel::TrayMessage(UINT event) {
  if (event == WM_LBUTTONUP || event == NIN_BALLOONUSERCLICK) return ShowMain();
  if (event != WM_RBUTTONUP) return;
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, 1, L"Abrir o Claquete");
  ::AppendMenuW(menu, MF_STRING, 2, L"Sair");
  POINT at = {};
  ::GetCursorPos(&at);
  ::SetForegroundWindow(window_);
  const int chosen = ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, at.x, at.y, 0, window_, nullptr);
  ::DestroyMenu(menu);
  if (chosen == 1) ShowMain();
  if (chosen == 2) {
    hidden_ = keep_alive_ = false;
    ClearNotice();
    ::PostMessageW(window_, WM_CLOSE, 0, 0);
  }
}

// Acorda o computador da suspensão no horário marcado, se o plano de energia do Windows permitir.
void NativeChannel::WakeAt(int64_t epoch_ms) {
  if (!timer_) timer_ = ::CreateWaitableTimerW(nullptr, TRUE, nullptr);
  if (!timer_) return;
  ::CancelWaitableTimer(timer_);
  if (epoch_ms <= 0) return;
  LARGE_INTEGER due = {};
  due.QuadPart = (epoch_ms + 11644473600000LL) * 10000LL;
  ::SetWaitableTimer(timer_, &due, 0, nullptr, nullptr, TRUE);
}

void NativeChannel::SavePlacement(HWND window) {
  WINDOWPLACEMENT place = {};
  place.length = sizeof(place);
  if (::GetWindowPlacement(window, &place)) ::RegSetKeyValueW(HKEY_CURRENT_USER, kKey, L"Janela", REG_BINARY, &place, sizeof(place));
}

void NativeChannel::RestorePlacement(HWND window) {
  WINDOWPLACEMENT place = {};
  DWORD size = sizeof(place);
  if (::RegGetValueW(HKEY_CURRENT_USER, kKey, L"Janela", RRF_RT_REG_BINARY, nullptr, &place, &size) != ERROR_SUCCESS || place.length != sizeof(place)) return;
  // Só volta se ainda houver um monitor nesse lugar. A janela continua oculta até o primeiro quadro.
  if (!::MonitorFromRect(&place.rcNormalPosition, MONITOR_DEFAULTTONULL)) return;
  const RECT& r = place.rcNormalPosition;
  ::SetWindowPos(window, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top, SWP_NOZORDER | SWP_NOACTIVATE);
}
