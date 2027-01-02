#ifndef RUNNER_NATIVE_CHANNEL_H_
#define RUNNER_NATIVE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <string>

// Funções do Windows usadas pelo aplicativo. O lado Dart está em lib/services/native.dart.
class NativeChannel {
 public:
  NativeChannel(flutter::BinaryMessenger* messenger, HWND window);
  ~NativeChannel();

  static constexpr UINT kTrayMessage = WM_APP + 1;

  void ClearNotice();
  bool keep_alive() const { return keep_alive_; }
  // Com trabalho em andamento, pergunta antes de fechar.
  bool MayClose() const;
  // Esconde a janela e deixa o ícone ao lado do relógio.
  void Hide(bool explain);
  void TrayMessage(UINT event);
  static void SavePlacement(HWND window);
  static void RestorePlacement(HWND window);

 private:
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Progress(int percent);
  void Notice(const std::wstring& title, const std::wstring& text);
  void ShowMain();
  void WakeAt(int64_t epoch_ms);

  HWND window_;
  HANDLE job_ = nullptr;
  HANDLE timer_ = nullptr;
  bool notice_ = false;
  bool hidden_ = false;
  bool keep_alive_ = false;
  bool working_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_NATIVE_CHANNEL_H_
