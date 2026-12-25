#include "device_channel.h"

// clang-format off
#include <unknwn.h>  // before C++/WinRT: lets it talk to classic COM interfaces
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <propkey.h>
#include <propvarutil.h>
#include <wincodec.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mmdeviceapi.h>
#include <endpointvolume.h>
#include <wbemidl.h>
#include <wrl/client.h>
#include <systemmediatransportcontrolsinterop.h>
#include <userconsentverifierinterop.h>
#undef GetCurrentTime
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Security.Credentials.UI.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Media.h>
#include <winrt/Windows.Storage.Streams.h>
// clang-format on

#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <deque>
#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <thread>
#include <vector>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;
namespace wm = winrt::Windows::Media;

constexpr UINT kRunPending = WM_APP + 0x51;  // "run the UI-thread work queue"

// ---------------------------------------------------------------- text and addresses

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

std::wstring Wide(const std::string& s) {
  if (s.empty()) return {};
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

// C:\a b\c.mkv -> file:///C:/a%20b/c.mkv (every byte outside the safe set percent-encoded, so Dart and mpv agree).
std::string FileUri(const std::wstring& path) {
  std::string p = Utf8(path);
  std::replace(p.begin(), p.end(), '\\', '/');
  const bool unc = p.rfind("//", 0) == 0;
  std::string out = unc ? "file:" : "file:///";
  static const char* hex = "0123456789ABCDEF";
  for (const unsigned char c : p) {
    if (isalnum(c) || c == '/' || c == ':' || c == '-' || c == '.' || c == '_' || c == '~') {
      out += static_cast<char>(c);
    } else {
      out += '%';
      out += hex[c >> 4];
      out += hex[c & 15];
    }
  }
  return out;
}

std::wstring PathFromUri(const std::string& uri) {
  std::string rest;
  if (uri.rfind("file:///", 0) == 0) {
    rest = uri.substr(8);
  } else if (uri.rfind("file://", 0) == 0) {
    rest = "//" + uri.substr(7);  // network share
  } else {
    return Wide(uri);  // already a plain path
  }
  std::string decoded;
  for (size_t i = 0; i < rest.size(); i++) {
    if (rest[i] == '%' && i + 2 < rest.size()) {
      decoded += static_cast<char>(std::stoi(rest.substr(i + 1, 2), nullptr, 16));
      i += 2;
    } else {
      decoded += rest[i];
    }
  }
  std::replace(decoded.begin(), decoded.end(), '/', '\\');
  return Wide(decoded);
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR p = nullptr;
  std::wstring r;
  if (SUCCEEDED(SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, nullptr, &p))) r = p;
  CoTaskMemFree(p);
  return r;
}

std::wstring Lower(std::wstring s) {
  std::transform(s.begin(), s.end(), s.begin(), [](wchar_t c) { return static_cast<wchar_t>(towlower(c)); });
  return s;
}

// ---------------------------------------------------------------- background workers

// One thread, one queue, COM ready. Long jobs run here so the window never freezes.
class Worker {
 public:
  Worker() : thread_([this] { Loop(); }) {}
  ~Worker() {
    {
      std::lock_guard<std::mutex> l(m_);
      stop_ = true;
    }
    cv_.notify_all();
    thread_.join();
  }
  void Run(std::function<void()> f) {
    {
      std::lock_guard<std::mutex> l(m_);
      q_.push_back(std::move(f));
    }
    cv_.notify_one();
  }

 private:
  void Loop() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    MFStartup(MF_VERSION, MFSTARTUP_LITE);
    for (;;) {
      std::function<void()> f;
      {
        std::unique_lock<std::mutex> l(m_);
        cv_.wait(l, [this] { return stop_ || !q_.empty(); });
        if (stop_) break;
        f = std::move(q_.front());
        q_.pop_front();
      }
      try {
        f();
      } catch (...) {
      }  // one bad file must not stop the queue
    }
    MFShutdown();
    winrt::uninit_apartment();
  }
  std::mutex m_;
  std::condition_variable cv_;
  std::deque<std::function<void()>> q_;
  bool stop_ = false;
  std::thread thread_;
};

// ---------------------------------------------------------------- the library

const std::set<std::wstring> kVideoExt = {L".mp4", L".mkv", L".avi", L".mov", L".wmv", L".webm", L".m4v",
                                          L".flv", L".ts", L".m2ts", L".mts", L".mpg", L".mpeg", L".3gp", L".ogv", L".hevc", L".h265"};
const std::set<std::wstring> kAudioExt = {L".mp3", L".flac", L".m4a", L".aac", L".ogg", L".oga", L".opus",
                                          L".wav", L".wma", L".aif", L".aiff", L".ape", L".wv"};

struct Props {
  uint64_t ms = 0;
  uint32_t width = 0, height = 0;
  std::wstring title, artist, album;
};

// Windows' own media details (the same ones Explorer shows): no file is opened for writing.
Props ReadProps(const std::wstring& path) {
  Props p;
  ComPtr<IPropertyStore> ps;
  if (FAILED(SHGetPropertyStoreFromParsingName(path.c_str(), nullptr, GPS_DEFAULT, IID_PPV_ARGS(&ps)))) return p;
  PROPVARIANT v;
  PropVariantInit(&v);
  if (SUCCEEDED(ps->GetValue(PKEY_Media_Duration, &v)) && v.vt == VT_UI8) p.ms = v.uhVal.QuadPart / 10000;
  PropVariantClear(&v);
  auto u32 = [&](REFPROPERTYKEY k) {
    uint32_t r = 0;
    if (SUCCEEDED(ps->GetValue(k, &v)) && v.vt == VT_UI4) r = v.ulVal;
    PropVariantClear(&v);
    return r;
  };
  auto str = [&](REFPROPERTYKEY k) {
    std::wstring r;
    PWSTR s = nullptr;
    if (SUCCEEDED(ps->GetValue(k, &v)) && v.vt != VT_EMPTY && SUCCEEDED(PropVariantToStringAlloc(v, &s))) {
      r = s;
      CoTaskMemFree(s);
    }
    PropVariantClear(&v);
    return r;
  };
  p.width = u32(PKEY_Video_FrameWidth);
  p.height = u32(PKEY_Video_FrameHeight);
  p.title = str(PKEY_Title);
  p.artist = str(PKEY_Music_Artist);
  if (p.artist.empty()) p.artist = str(PKEY_Music_AlbumArtist);
  p.album = str(PKEY_Music_AlbumTitle);
  return p;
}

std::vector<uint8_t> Encode(IWICImagingFactory* wic, IWICBitmapSource* src, REFGUID container);

// Thumbnails and covers as JPEG (a tenth of the memory of PNG; the app keeps up to 300), from Windows' own thumbnail cache. Only real pictures: no generic file icons.
std::vector<uint8_t> Picture(const std::wstring& path, int w, int h) {
  ComPtr<IShellItemImageFactory> f;
  if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&f)))) return {};
  HBITMAP bmp = nullptr;
  if (FAILED(f->GetImage(SIZE{w, h}, SIIGBF_BIGGERSIZEOK | SIIGBF_THUMBNAILONLY, &bmp)) || !bmp) return {};
  std::vector<uint8_t> out;
  ComPtr<IWICImagingFactory> wic;
  ComPtr<IWICBitmap> src;
  if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic))) &&
      SUCCEEDED(wic->CreateBitmapFromHBITMAP(bmp, nullptr, WICBitmapIgnoreAlpha, &src))) {
    out = Encode(wic.Get(), src.Get(), GUID_ContainerFormatJpeg);
  }
  DeleteObject(bmp);
  return out;
}

// A picture as PNG or JPEG bytes (24-bit colour).
std::vector<uint8_t> Encode(IWICImagingFactory* wic, IWICBitmapSource* src, REFGUID container) {
  std::vector<uint8_t> out;
  ComPtr<IWICFormatConverter> conv;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> enc;
  ComPtr<IWICBitmapFrameEncode> frame;
  UINT bw = 0, bh = 0;
  WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
  if (SUCCEEDED(wic->CreateFormatConverter(&conv)) &&
      SUCCEEDED(conv->Initialize(src, GUID_WICPixelFormat24bppBGR, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)) &&
      SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
      SUCCEEDED(wic->CreateEncoder(container, nullptr, &enc)) &&
      SUCCEEDED(enc->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
      SUCCEEDED(enc->CreateNewFrame(&frame, nullptr)) && SUCCEEDED(frame->Initialize(nullptr)) &&
      SUCCEEDED(conv->GetSize(&bw, &bh)) && SUCCEEDED(frame->SetSize(bw, bh)) &&
      SUCCEEDED(frame->SetPixelFormat(&fmt)) && SUCCEEDED(frame->WriteSource(conv.Get(), nullptr)) &&
      SUCCEEDED(frame->Commit()) && SUCCEEDED(enc->Commit())) {
    HGLOBAL mem = nullptr;
    STATSTG st{};
    if (SUCCEEDED(GetHGlobalFromStream(stream.Get(), &mem)) && SUCCEEDED(stream->Stat(&st, STATFLAG_NONAME))) {
      const auto* p = static_cast<const uint8_t*>(GlobalLock(mem));
      if (p) out.assign(p, p + st.cbSize.QuadPart);
      GlobalUnlock(mem);
    }
  }
  return out;
}

// The seek preview: a small JPEG of the video near [ms] (the key frame at or before it, which is quick to reach).
// Keeps the file open between calls while the user scrubs the same video. Used from one worker thread only.
class Previewer {
 public:
  std::vector<uint8_t> FrameAt(const std::wstring& path, int64_t ms) {
    if (path != path_ && !Open(path)) return {};
    PROPVARIANT at;
    InitPropVariantFromInt64(ms * 10000, &at);
    const HRESULT hr = reader_->SetCurrentPosition(GUID_NULL, at);
    PropVariantClear(&at);
    if (FAILED(hr)) return {};
    const DWORD video = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
    for (int tries = 0; tries < 50; tries++) {
      DWORD flags = 0;
      ComPtr<IMFSample> s;
      if (FAILED(reader_->ReadSample(video, 0, nullptr, &flags, nullptr, &s)) || (flags & MF_SOURCE_READERF_ENDOFSTREAM)) return {};
      if (s) return Picture(s.Get());
    }
    return {};
  }

 private:
  bool Open(const std::wstring& path) {
    path_.clear();
    reader_.Reset();
    ComPtr<IMFAttributes> attrs;
    ComPtr<IMFMediaType> want, got;
    const DWORD video = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
    if (FAILED(MFCreateAttributes(&attrs, 1)) || FAILED(attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE)) ||
        FAILED(MFCreateSourceReaderFromURL(path.c_str(), attrs.Get(), &reader_))) {
      return false;
    }
    reader_->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
    reader_->SetStreamSelection(video, TRUE);
    MFCreateMediaType(&want);
    want->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    want->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    if (FAILED(reader_->SetCurrentMediaType(video, nullptr, want.Get())) || FAILED(reader_->GetCurrentMediaType(video, &got)) ||
        FAILED(MFGetAttributeSize(got.Get(), MF_MT_FRAME_SIZE, &w_, &h_)) || !w_ || !h_) {
      reader_.Reset();
      return false;
    }
    stride_ = static_cast<INT32>(MFGetAttributeUINT32(got.Get(), MF_MT_DEFAULT_STRIDE, w_ * 4));
    path_ = path;
    return true;
  }

  std::vector<uint8_t> Picture(IMFSample* s) {
    ComPtr<IMFMediaBuffer> b;
    BYTE* data = nullptr;
    DWORD len = 0;
    if (FAILED(s->ConvertToContiguousBuffer(&b)) || FAILED(b->Lock(&data, nullptr, &len))) return {};
    const UINT pitch = static_cast<UINT>(std::abs(stride_));
    std::vector<uint8_t> top(static_cast<size_t>(w_) * 4 * h_);
    if (len >= pitch * h_ && pitch >= w_ * 4) {  // copy rows top-down (RGB frames are often stored bottom-up)
      for (UINT y = 0; y < h_; y++) {
        const UINT from = stride_ < 0 ? h_ - 1 - y : y;
        memcpy(&top[static_cast<size_t>(y) * w_ * 4], data + static_cast<size_t>(from) * pitch, w_ * 4);
      }
    }
    b->Unlock();
    if (len < pitch * h_) return {};
    ComPtr<IWICImagingFactory> wic;
    ComPtr<IWICBitmap> bmp;
    ComPtr<IWICBitmapScaler> scaler;
    const UINT tw = std::min<UINT>(320, w_), th = std::max<UINT>(1, h_ * tw / w_);
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic))) ||
        FAILED(wic->CreateBitmapFromMemory(w_, h_, GUID_WICPixelFormat32bppBGR, w_ * 4, static_cast<UINT>(top.size()), top.data(), &bmp)) ||
        FAILED(wic->CreateBitmapScaler(&scaler)) || FAILED(scaler->Initialize(bmp.Get(), tw, th, WICBitmapInterpolationModeFant))) {
      return {};
    }
    return Encode(wic.Get(), scaler.Get(), GUID_ContainerFormatJpeg);
  }

  std::wstring path_;
  ComPtr<IMFSourceReader> reader_;
  UINT32 w_ = 0, h_ = 0;
  INT32 stride_ = 0;
};

// ---------------------------------------------------------------- music analysis (same as Spectrum.kt)

constexpr int kFps = 30, kBands = 32, kN = 1024;
constexpr double kPi = 3.14159265358979323846;
constexpr LONGLONG kMaxDuration = 30LL * 60 * 10000000;       // songs: 30 min in 100 ns units
constexpr LONGLONG kMaxDurationLong = 4LL * 3600 * 10000000;  // films, for subtitle auto sync

void Fft(std::vector<double>& re, std::vector<double>& im) {
  const size_t n = re.size();
  // Every length uses the same few angles: worked out once, not for each of the millions of steps in a song.
  static const auto turn = [] {
    std::vector<std::pair<double, double>> t(kN / 2);
    for (int k = 0; k < kN / 2; k++) t[k] = {cos(-2 * kPi * k / kN), sin(-2 * kPi * k / kN)};
    return t;
  }();
  for (size_t i = 1, j = 0; i < n; i++) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      std::swap(re[i], re[j]);
      std::swap(im[i], im[j]);
    }
  }
  for (size_t len = 2; len <= n; len <<= 1) {
    for (size_t i = 0; i < n; i += len) {
      for (size_t k = 0; k < len / 2; k++) {
        const auto [wr, wi] = turn[k * (n / len)];
        const double ur = re[i + k], ui = im[i + k];
        const double vr = re[i + k + len / 2] * wr - im[i + k + len / 2] * wi;
        const double vi = re[i + k + len / 2] * wi + im[i + k + len / 2] * wr;
        re[i + k] = ur + vr;
        im[i + k] = ui + vi;
        re[i + k + len / 2] = ur - vr;
        im[i + k + len / 2] = ui - vi;
      }
    }
  }
}

std::atomic<int> g_generation{0};  // a newer request cancels an older one
std::atomic<bool> g_quit{false};    // the app is closing: long background work stops

std::optional<std::vector<uint8_t>> Analyse(const std::wstring& path, int gen, LONGLONG maxDuration) {
  ComPtr<IMFSourceReader> r;
  if (FAILED(MFCreateSourceReaderFromURL(path.c_str(), nullptr, &r))) return std::nullopt;
  PROPVARIANT d;
  PropVariantInit(&d);
  if (SUCCEEDED(r->GetPresentationAttribute(static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION, &d)) &&
      d.vt == VT_UI8 && static_cast<LONGLONG>(d.uhVal.QuadPart) > maxDuration) {
    return std::nullopt;
  }
  PropVariantClear(&d);
  const DWORD audio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
  r->SetStreamSelection(static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
  r->SetStreamSelection(audio, TRUE);
  ComPtr<IMFMediaType> want, got;
  MFCreateMediaType(&want);
  want->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
  want->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_Float);
  if (FAILED(r->SetCurrentMediaType(audio, nullptr, want.Get())) || FAILED(r->GetCurrentMediaType(audio, &got))) return std::nullopt;
  const UINT32 rate = MFGetAttributeUINT32(got.Get(), MF_MT_AUDIO_SAMPLES_PER_SECOND, 44100);
  const UINT32 channels = std::max<UINT32>(1, MFGetAttributeUINT32(got.Get(), MF_MT_AUDIO_NUM_CHANNELS, 2));
  const UINT32 hop = std::max<UINT32>(1, rate / kFps);

  std::vector<float> ring(kN, 0.f);
  std::vector<double> window(kN), re(kN), im(kN);
  for (int i = 0; i < kN; i++) window[i] = 0.5 - 0.5 * cos(2 * kPi * i / (kN - 1));
  size_t pos = 0;
  UINT32 sinceHop = 0;
  std::vector<uint8_t> out;
  const double lo = 40, hi = std::min(16000.0, rate / 2.0);

  for (;;) {
    if (gen != g_generation || g_quit) return std::nullopt;
    DWORD flags = 0;
    ComPtr<IMFSample> s;
    if (FAILED(r->ReadSample(audio, 0, nullptr, &flags, nullptr, &s))) return std::nullopt;
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (!s) continue;
    ComPtr<IMFMediaBuffer> b;
    if (FAILED(s->ConvertToContiguousBuffer(&b))) continue;
    BYTE* data = nullptr;
    DWORD len = 0;
    if (FAILED(b->Lock(&data, nullptr, &len))) continue;
    const auto* f = reinterpret_cast<const float*>(data);
    const size_t frames = len / sizeof(float) / channels;
    for (size_t i = 0; i < frames; i++) {
      float sum = 0;
      for (UINT32 c = 0; c < channels; c++) sum += f[i * channels + c];
      ring[pos] = sum / static_cast<float>(channels);
      pos = (pos + 1) % kN;
      if (++sinceHop < hop) continue;
      sinceHop = 0;
      for (int k = 0; k < kN; k++) {
        re[k] = ring[(pos + k) % kN] * window[k];
        im[k] = 0;
      }
      Fft(re, im);
      for (int k = 0; k < kBands; k++) {
        const double f0 = lo * pow(hi / lo, static_cast<double>(k) / kBands);
        const double f1 = lo * pow(hi / lo, static_cast<double>(k + 1) / kBands);
        const int b0 = std::max(1, static_cast<int>(f0 * kN / rate));
        const int b1 = std::max(b0 + 1, static_cast<int>(f1 * kN / rate));
        double peak = 0;
        for (int j = b0; j < std::min(b1, kN / 2); j++) peak = std::max(peak, std::hypot(re[j], im[j]));
        const double db = 20 * log10(peak / (kN / 4.0) + 1e-9);  // 0 dB ~ full-scale sine
        out.push_back(static_cast<uint8_t>(std::clamp((db + 60) / 60, 0.0, 1.0) * 255));
      }
    }
    b->Unlock();
  }
  return out;
}

// ---------------------------------------------------------------- volume and brightness

ComPtr<IAudioEndpointVolume> Speakers() {
  ComPtr<IMMDeviceEnumerator> e;
  ComPtr<IMMDevice> d;
  ComPtr<IAudioEndpointVolume> v;
  if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&e))) &&
      SUCCEEDED(e->GetDefaultAudioEndpoint(eRender, eMultimedia, &d))) {
    d->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(v.GetAddressOf()));
  }
  return v;
}

// Laptop screens through WMI (the same control as the Windows brightness slider). Separate monitors usually say no.
class Bstr {
 public:
  explicit Bstr(const wchar_t* s) : b_(SysAllocString(s)) {}
  ~Bstr() { SysFreeString(b_); }
  operator BSTR() const { return b_; }

 private:
  BSTR b_;
};

ComPtr<IWbemServices> Wmi() {
  ComPtr<IWbemLocator> loc;
  ComPtr<IWbemServices> svc;
  if (FAILED(CoCreateInstance(CLSID_WbemLocator, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&loc))) ||
      FAILED(loc->ConnectServer(Bstr(L"ROOT\\WMI"), nullptr, nullptr, nullptr, 0, nullptr, nullptr, &svc))) {
    return nullptr;
  }
  CoSetProxyBlanket(svc.Get(), RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, nullptr, RPC_C_AUTHN_LEVEL_CALL,
                    RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, EOAC_NONE);
  return svc;
}

ComPtr<IWbemClassObject> FirstOf(IWbemServices* svc, const wchar_t* query) {
  ComPtr<IEnumWbemClassObject> en;
  ComPtr<IWbemClassObject> obj;
  ULONG got = 0;
  if (FAILED(svc->ExecQuery(Bstr(L"WQL"), Bstr(query), WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY, nullptr, &en)) ||
      FAILED(en->Next(5000, 1, &obj, &got)) || got == 0) {
    return nullptr;
  }
  return obj;
}

int GetScreenBrightness() {  // 0-100, or -1 if this screen can't be set
  auto svc = Wmi();
  if (!svc) return -1;
  auto obj = FirstOf(svc.Get(), L"SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE");
  if (!obj) return -1;
  VARIANT v;
  VariantInit(&v);
  int r = -1;
  if (SUCCEEDED(obj->Get(L"CurrentBrightness", 0, &v, nullptr, nullptr)) && SUCCEEDED(VariantChangeType(&v, &v, 0, VT_I4))) r = v.lVal;
  VariantClear(&v);
  return r;
}

void SetScreenBrightness(int percent) {
  auto svc = Wmi();
  if (!svc) return;
  auto inst = FirstOf(svc.Get(), L"SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE");
  ComPtr<IWbemClassObject> cls, def, in;
  VARIANT path, timeout, level;
  VariantInit(&path);
  VariantInit(&timeout);
  VariantInit(&level);
  if (inst && SUCCEEDED(inst->Get(L"__PATH", 0, &path, nullptr, nullptr)) &&
      SUCCEEDED(svc->GetObject(Bstr(L"WmiMonitorBrightnessMethods"), 0, nullptr, &cls, nullptr)) &&
      SUCCEEDED(cls->GetMethod(L"WmiSetBrightness", 0, &def, nullptr)) && SUCCEEDED(def->SpawnInstance(0, &in))) {
    timeout.vt = VT_I4;
    timeout.lVal = 0;
    level.vt = VT_UI1;
    level.bVal = static_cast<BYTE>(std::clamp(percent, 0, 100));
    in->Put(L"Timeout", 0, &timeout, 0);
    in->Put(L"Brightness", 0, &level, 0);
    svc->ExecMethod(path.bstrVal, Bstr(L"WmiSetBrightness"), 0, nullptr, in.Get(), nullptr, nullptr);
  }
  VariantClear(&path);
}

// ---------------------------------------------------------------- the channel

class Device : public std::enable_shared_from_this<Device> {
 public:
  Device(flutter::BinaryMessenger* messenger, HWND window)
      : window_(window),
        channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(messenger, "showbo/device",
                                                                          &flutter::StandardMethodCodec::GetInstance())) {}

  void Start() {
    std::weak_ptr<Device> weak = weak_from_this();
    channel_->SetMethodCallHandler([weak](const auto& call, auto result) {
      if (auto self = weak.lock()) self->Handle(call, std::move(result));
    });
  }

  void RunPending() {
    std::deque<std::function<void()>> q;
    {
      std::lock_guard<std::mutex> l(m_);
      q.swap(pending_);
    }
    for (auto& f : q) f();
  }

  void Shutdown() {
    g_quit = true;  // background searches stop now, so the app doesn't linger after its window closes
    if (original_brightness_ >= 0) SetScreenBrightness(original_brightness_);  // the screen goes back to how it was
    original_brightness_ = -1;
    g_generation++;
    io_.reset();
    scan_.reset();
    analyser_.reset();
    slow_.reset();
    preview_.reset();
  }

  // Another ShowBo started with a file (double-clicked in Explorer) handed it over: play it here.
  // If the app is still starting and not listening yet, the file waits until it asks ("takeOpened").
  void Opened(const std::wstring& path) {
    EncodableMap file{
        {"uri", FileUri(path)},
        {"name", Utf8(fs::path(path).filename().wstring())},
        {"type", std::string()},
    };
    std::weak_ptr<Device> weak = weak_from_this();
    auto keep = [weak, file] {
      if (auto self = weak.lock()) self->waiting_ = file;
    };
    channel_->InvokeMethod("opened", std::make_unique<EncodableValue>(file),
                           std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
                               nullptr, [keep](const std::string&, const std::string&, const EncodableValue*) { keep(); },
                               [keep] { keep(); }));
  }

 private:
  using Result = std::shared_ptr<flutter::MethodResult<EncodableValue>>;

  // Hands [f] to the UI thread: Flutter answers may only be sent from there.
  void Post(std::function<void()> f) {
    {
      std::lock_guard<std::mutex> l(m_);
      pending_.push_back(std::move(f));
    }
    PostMessage(window_, kRunPending, 0, 0);
  }

  void Answer(const Result& r, EncodableValue v) {
    Post([r, v = std::move(v)] { r->Success(v); });
  }

  // The same file gets the same id every run (a hash of its path), so a saved library stays valid.
  int64_t IdFor(const std::wstring& path) {
    const auto key = Lower(path);
    uint64_t h = 1469598103934665603ULL;
    for (wchar_t c : key) h = (h ^ static_cast<uint64_t>(c)) * 1099511628211ULL;
    const auto id = static_cast<int64_t>(h & ((1ULL << 52) - 1));  // fits a Dart number on every platform
    std::lock_guard<std::mutex> l(ids_m_);
    paths_[id] = path;
    return id;
  }

  std::wstring PathFor(int64_t id) {
    std::lock_guard<std::mutex> l(ids_m_);
    auto it = paths_.find(id);
    return it == paths_.end() ? std::wstring() : it->second;
  }

  // Every video and song on this PC, like the phone's media index, found in one walk: the user's own media folders on
  // the Windows drive, and every other internal or USB drive (D:, E:…) in full, minus program, game and system folders.
  // Stops early when the app closes.
  void Walk(std::vector<fs::directory_entry>& videos, std::vector<fs::directory_entry>& songs) {
    static const std::set<std::wstring> kSkip = {L"windows", L"program files", L"program files (x86)", L"programdata", L"appdata",
                                                 L"windowsapps", L"steamlibrary", L"steamapps", L"epic games", L"xboxgames",
                                                 L"node_modules", L"$windows.~bt", L"$windows.~ws", L"recovery"};
    std::vector<std::wstring> roots;
    for (const auto* id : {&FOLDERID_Videos, &FOLDERID_Music, &FOLDERID_Downloads, &FOLDERID_Desktop}) roots.push_back(KnownFolder(*id));
    wchar_t windir[MAX_PATH] = {};
    GetWindowsDirectoryW(windir, MAX_PATH);
    const DWORD drives = GetLogicalDrives();
    for (int i = 0; i < 26; i++) {
      if (!(drives & (1u << i))) continue;
      const std::wstring root = std::wstring(1, static_cast<wchar_t>(L'A' + i)) + L":\\";
      const UINT type = GetDriveTypeW(root.c_str());
      if ((type == DRIVE_FIXED || type == DRIVE_REMOVABLE) && towupper(windir[0]) != root[0]) roots.push_back(root);
    }
    std::set<std::wstring> seen;
    for (const auto& root : roots) {
      if (root.empty()) continue;
      std::vector<fs::path> todo{root};
      while (!todo.empty() && !g_quit) {
        const auto folder = std::move(todo.back());
        todo.pop_back();
        std::error_code ec;  // a folder that can't be read is left out; the rest of the drive is still searched
        fs::directory_iterator it(folder, fs::directory_options::skip_permission_denied, ec), end;
        for (; !ec && it != end && !g_quit; it.increment(ec)) {
          std::error_code e;
          // Asks the disk again only for folders and media files: a drive holds far more other files than those.
          auto hidden = [&] {
            const auto attrs = GetFileAttributesW(it->path().c_str());
            return attrs != INVALID_FILE_ATTRIBUTES && (attrs & (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM));
          };
          if (it->is_directory(e)) {
            // Links to other folders are not followed: they could lead in a circle.
            if (it->symlink_status(e).type() == fs::file_type::directory && !kSkip.count(Lower(it->path().filename().wstring())) && !hidden()) {
              todo.push_back(it->path());
            }
            continue;
          }
          const auto ext = Lower(it->path().extension().wstring());
          auto* into = kVideoExt.count(ext) ? &videos : kAudioExt.count(ext) ? &songs : nullptr;
          if (!into || !it->is_regular_file(e) || hidden()) continue;
          if (ext == L".ts" && it->file_size(e) < 1024 * 1024) continue;  // .ts is also TypeScript code; a video is never that small
          if (seen.insert(Lower(it->path().wstring())).second) into->push_back(*it);
        }
      }
    }
  }

  // What the app already knows about each file from its saved library, keyed by lower-case path.
  struct Known {
    int64_t size = -1, modified = -1, ms = 0, width = 0, height = 0;
    std::string title, artist, album;
  };
  static std::map<std::wstring, Known> ReadKnown(const EncodableValue* list) {
    std::map<std::wstring, Known> out;
    const auto* l = list ? std::get_if<EncodableList>(list) : nullptr;
    if (!l) return out;
    for (const auto& e : *l) {
      const auto* m = std::get_if<EncodableMap>(&e);
      if (!m) continue;
      auto get = [&](const char* k) -> const EncodableValue* {
        auto it = m->find(EncodableValue(k));
        return it == m->end() ? nullptr : &it->second;
      };
      auto num = [&](const char* k) -> int64_t { const auto* v = get(k); return v && !v->IsNull() ? v->LongValue() : 0; };
      auto str = [&](const char* k) { const auto* v = get(k); const auto* s = v ? std::get_if<std::string>(v) : nullptr; return s ? *s : std::string(); };
      const auto uri = str("uri");
      if (uri.empty()) continue;
      Known k;
      k.size = num("size");
      k.modified = num("modified");
      k.ms = num("durationMs");
      k.width = num("width");
      k.height = num("height");
      k.title = str("title");
      k.artist = str("artist");
      k.album = str("album");
      out[Lower(PathFromUri(uri))] = std::move(k);
    }
    return out;
  }

  static int64_t UnixSeconds(const fs::file_time_type& t) {
    return (static_cast<int64_t>(t.time_since_epoch().count()) - 116444736000000000LL) / 10000000;  // MSVC: 100 ns since 1601
  }

  // Windows' media details for many files, four at a time (each file is a slow disk read on a hard drive).
  static std::vector<Props> ReadAllProps(const std::vector<std::wstring>& paths) {
    std::vector<Props> out(paths.size());
    std::atomic<size_t> next{0};
    auto work = [&] {
      ::SetThreadPriority(::GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);  // low disk and processor priority
      CoInitializeEx(nullptr, COINIT_MULTITHREADED);
      for (size_t i; (i = next++) < paths.size() && !g_quit;) out[i] = ReadProps(paths[i]);
      CoUninitialize();
    };
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; t++) threads.emplace_back(work);
    for (auto& t : threads) t.join();
    return out;
  }

  // The whole library in one go. [quick]: names, sizes and dates only (shown at once on the very first run).
  // Otherwise files the app already knows (same size and date) keep their saved details; only new or changed
  // files are read. Videos come newest first, songs by title, like the phone's index.
  EncodableMap Library(bool quick, const std::map<std::wstring, Known>& known) {
    // Background priority (disk too): a video playing from the same drive always comes first.
    ::SetThreadPriority(::GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);
    std::vector<fs::directory_entry> vids, songs;
    Walk(vids, songs);
    auto describe = [&](std::vector<fs::directory_entry>& files, bool video) {
      struct Row { fs::path path; int64_t size, modified; Props props; };
      std::vector<Row> rows;
      std::vector<std::wstring> todo;
      std::vector<size_t> todoRow;
      for (auto& f : files) {
        std::error_code ec;
        Row r{f.path(), static_cast<int64_t>(f.file_size(ec)), UnixSeconds(f.last_write_time(ec)), {}};
        auto k = known.find(Lower(r.path.wstring()));
        if (k != known.end() && k->second.size == r.size && k->second.modified == r.modified) {
          r.props.ms = static_cast<uint64_t>(k->second.ms);
          r.props.width = static_cast<uint32_t>(k->second.width);
          r.props.height = static_cast<uint32_t>(k->second.height);
          r.props.title = Wide(k->second.title);
          r.props.artist = Wide(k->second.artist);
          r.props.album = Wide(k->second.album);
        } else if (!quick) {
          todo.push_back(r.path.wstring());
          todoRow.push_back(rows.size());
        }
        rows.push_back(std::move(r));
      }
      const auto props = ReadAllProps(todo);
      for (size_t i = 0; i < todo.size(); i++) rows[todoRow[i]].props = props[i];
      if (video) {
        std::sort(rows.begin(), rows.end(), [](const Row& x, const Row& y) { return x.modified > y.modified; });
      } else {
        auto title = [](const Row& r) { return Lower(r.props.title.empty() ? r.path.stem().wstring() : r.props.title); };
        std::sort(rows.begin(), rows.end(), [&](const Row& x, const Row& y) { return title(x) < title(y); });
      }
      EncodableList out;
      for (const auto& r : rows) {
        const auto p = r.path.wstring();
        EncodableMap m{
            {"id", IdFor(p)},
            {"uri", FileUri(p)},
            {"size", r.size},
            {"modified", r.modified},
            {"durationMs", static_cast<int64_t>(r.props.ms)},
        };
        if (video) {
          m[EncodableValue("name")] = Utf8(r.path.filename().wstring());
          m[EncodableValue("folder")] = Utf8(r.path.parent_path().filename().wstring());
          m[EncodableValue("width")] = static_cast<int64_t>(r.props.width);
          m[EncodableValue("height")] = static_cast<int64_t>(r.props.height);
        } else {
          m[EncodableValue("title")] = Utf8(r.props.title.empty() ? r.path.stem().wstring() : r.props.title);
          m[EncodableValue("artist")] = Utf8(r.props.artist);
          m[EncodableValue("album")] = Utf8(r.props.album);
          m[EncodableValue("albumId")] = static_cast<int64_t>(0);
        }
        out.push_back(std::move(m));
      }
      return out;
    };
    return EncodableMap{{"videos", describe(vids, true)}, {"songs", describe(songs, false)}};
  }

  static const EncodableValue* Arg(const flutter::MethodCall<EncodableValue>& call, const char* key) {
    const auto* m = std::get_if<EncodableMap>(call.arguments());
    if (!m) return nullptr;
    auto it = m->find(EncodableValue(key));
    return it == m->end() ? nullptr : &it->second;
  }
  static int64_t IntArg(const flutter::MethodCall<EncodableValue>& call, const char* key) {
    const auto* v = Arg(call, key);
    return v ? v->LongValue() : 0;
  }
  static double DoubleArg(const flutter::MethodCall<EncodableValue>& call, const char* key) {
    const auto* v = Arg(call, key);
    return v && std::holds_alternative<double>(*v) ? std::get<double>(*v) : 0;
  }
  static std::string StringArg(const flutter::MethodCall<EncodableValue>& call, const char* key) {
    const auto* v = Arg(call, key);
    return v && std::holds_alternative<std::string>(*v) ? std::get<std::string>(*v) : std::string();
  }
  static bool BoolArg(const flutter::MethodCall<EncodableValue>& call, const char* key) {
    const auto* v = Arg(call, key);
    return v && std::holds_alternative<bool>(*v) && std::get<bool>(*v);
  }

  void Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> raw) {
    Result r(std::move(raw));
    const auto& m = call.method_name();
    auto self = shared_from_this();
    if (m == "filesDir") {
      const auto dir = KnownFolder(FOLDERID_RoamingAppData) + L"\\ShowBo";
      std::error_code ec;
      fs::create_directories(dir, ec);
      r->Success(EncodableValue(Utf8(dir)));
    } else if (m == "hasAccess" || m == "requestAccess") {
      r->Success(EncodableValue(true));  // desktop apps can read the user's own media folders without a prompt
    } else if (m == "library") {
      const bool quick = BoolArg(call, "quick");
      auto known = ReadKnown(Arg(call, "known"));
      scan_->Run([self, r, quick, known = std::move(known)] { self->Answer(r, EncodableValue(self->Library(quick, known))); });
    } else if (m == "thumbnail" || m == "art") {
      auto path = PathFor(IntArg(call, "id"));
      if (path.empty() && !StringArg(call, "uri").empty()) path = PathFromUri(StringArg(call, "uri"));  // from the saved library, before the scan
      const int w = m == "art" ? 512 : 320, h = m == "art" ? 512 : 180;
      io_->Run([self, r, path, w, h] {
        ::SetThreadPriority(::GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);  // never slows a playing video
        auto png = path.empty() ? std::vector<uint8_t>() : Picture(path, w, h);
        self->Answer(r, png.empty() ? EncodableValue() : EncodableValue(std::move(png)));
      });
    } else if (m == "spectrum") {
      const auto path = PathFromUri(StringArg(call, "uri"));
      const int gen = ++g_generation;
      const LONGLONG max = BoolArg(call, "long") ? kMaxDurationLong : kMaxDuration;
      analyser_->Run([self, r, path, gen, max] {
        auto data = Analyse(path, gen, max);
        self->Answer(r, data ? EncodableValue(EncodableMap{{"fps", kFps}, {"bands", kBands}, {"data", std::move(*data)}})
                             : EncodableValue());
      });
    } else if (m == "takeOpened") {
      r->Success(waiting_ ? EncodableValue(*waiting_) : EncodableValue());
      waiting_.reset();
    } else if (m == "frameAt") {
      const auto path = PathFromUri(StringArg(call, "uri"));
      const int64_t ms = IntArg(call, "ms");
      preview_->Run([self, r, path, ms] {
        auto jpg = self->previewer_.FrameAt(path, ms);
        self->Answer(r, jpg.empty() ? EncodableValue() : EncodableValue(std::move(jpg)));
      });
    } else if (m == "mediaUpdate") {
      MediaUpdate(call);
      r->Success();
    } else if (m == "mediaStop") {
      if (smtc_) {
        smtc_.IsEnabled(false);
        smtc_.DisplayUpdater().ClearAll();
      }
      r->Success();
    } else if (m == "moveToBack") {
      ShowWindow(window_, SW_MINIMIZE);
      r->Success();
    } else if (m == "delete") {
      std::vector<std::wstring> paths;
      if (const auto* list = std::get_if<EncodableList>(Arg(call, "uris"))) {
        for (const auto& u : *list) {
          if (const auto* s = std::get_if<std::string>(&u)) paths.push_back(PathFromUri(*s));
        }
      }
      r->Success(EncodableValue(Recycle(paths)));
    } else if (m == "deleteIsTrash") {
      r->Success(EncodableValue(true));
    } else if (m == "getVolume") {
      float v = 0;
      auto s = Speakers();
      if (s) s->GetMasterVolumeLevelScalar(&v);
      r->Success(EncodableValue(static_cast<double>(v)));
    } else if (m == "setVolume") {
      if (auto s = Speakers()) s->SetMasterVolumeLevelScalar(static_cast<float>(std::clamp(DoubleArg(call, "value"), 0.0, 1.0)), nullptr);
      r->Success();
    } else if (m == "brightnessSupported") {
      slow_->Run([self, r] { self->Answer(r, EncodableValue(GetScreenBrightness() >= 0)); });
    } else if (m == "getBrightness") {
      slow_->Run([self, r] {
        const int b = self->original_brightness_ >= 0 ? GetScreenBrightness() : -1;  // null until the app changes it, as on Android
        self->Answer(r, EncodableValue(b < 0 ? -1.0 : b / 100.0));
      });
    } else if (m == "setBrightness") {
      const double v = DoubleArg(call, "value");
      wanted_brightness_ = v < 0 ? -1 : static_cast<int>(std::lround(v * 100));
      if (!brightness_busy_.exchange(true)) {
        slow_->Run([self] {  // only the newest value is applied: a dragged slider sends many
          int last = -2;
          while (self->wanted_brightness_ != last) {
            last = self->wanted_brightness_;
            if (last < 0) {
              if (self->original_brightness_ >= 0) SetScreenBrightness(self->original_brightness_);
              self->original_brightness_ = -1;
            } else {
              if (self->original_brightness_ < 0) self->original_brightness_ = GetScreenBrightness();
              if (self->original_brightness_ >= 0) SetScreenBrightness(last);
            }
          }
          self->brightness_busy_ = false;
        });
      }
      r->Success();
    } else if (m == "lowEnd") {
      MEMORYSTATUSEX mem{sizeof(mem)};
      GlobalMemoryStatusEx(&mem);
      r->Success(EncodableValue(mem.ullTotalPhys < 3500000000ULL));
    } else if (m == "setFullscreen") {
      SetFullscreen(BoolArg(call, "value"));
      r->Success();
    } else if (m == "setMini") {
      SetMini(BoolArg(call, "value"), DoubleArg(call, "shape"));
      r->Success();
    } else if (m == "share") {
      std::vector<std::wstring> paths;
      if (const auto* list = std::get_if<EncodableList>(Arg(call, "uris"))) {
        for (const auto& u : *list) {
          if (const auto* s = std::get_if<std::string>(&u)) paths.push_back(PathFromUri(*s));
        }
      }
      Share(std::move(paths), r);
    } else if (m == "showInFolder") {
      PIDLIST_ABSOLUTE item = nullptr;
      if (SUCCEEDED(SHParseDisplayName(PathFromUri(StringArg(call, "uri")).c_str(), nullptr, &item, 0, nullptr))) {
        SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
        CoTaskMemFree(item);
      }
      r->Success();
    } else if (m == "confirmOwner") {
      ConfirmOwner(Wide(StringArg(call, "why")), r);
    } else if (m == "picturesDir") {
      const auto dir = KnownFolder(FOLDERID_Pictures) + L"\\ShowBo";
      std::error_code ec;
      fs::create_directories(dir, ec);
      r->Success(ec ? EncodableValue() : EncodableValue(Utf8(dir)));
    } else if (m == "openUrl") {
      // Hands an https address to the default browser; ShowBo itself never goes online.
      const auto url = StringArg(call, "url");
      r->Success(EncodableValue(url.rfind("https://", 0) == 0 &&
                                reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open", Wide(url).c_str(), nullptr, nullptr, SW_SHOWNORMAL)) > 32));
    } else if (m == "isFullscreen") {
      r->Success(EncodableValue(!(GetWindowLong(window_, GWL_STYLE) & WS_OVERLAPPEDWINDOW)));
    } else {
      r->NotImplemented();
    }
  }

  // Moves files to the Recycle Bin. Windows asks first if the user's Recycle Bin settings say so,
  // and always before deleting anything that can't go to the bin.
  bool Recycle(const std::vector<std::wstring>& paths) {
    ComPtr<IFileOperation> op;
    if (paths.empty() || FAILED(CoCreateInstance(CLSID_FileOperation, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&op)))) return false;
    op->SetOwnerWindow(window_);
    op->SetOperationFlags(FOF_ALLOWUNDO | FOFX_RECYCLEONDELETE | FOFX_ADDUNDORECORD);
    for (const auto& p : paths) {
      ComPtr<IShellItem> item;
      if (SUCCEEDED(SHCreateItemFromParsingName(p.c_str(), nullptr, IID_PPV_ARGS(&item)))) op->DeleteItem(item.Get(), nullptr);
    }
    BOOL aborted = FALSE;
    return SUCCEEDED(op->PerformOperations()) && SUCCEEDED(op->GetAnyOperationsAborted(&aborted)) && !aborted;
  }

  // A small window that stays above the others, in the corner it is on; off puts the window back where it was.
  void SetMini(bool on, double shape) {
    if (on == mini_) return;
    if (on) {
      MONITORINFO mi{sizeof(mi)};
      if (!GetWindowPlacement(window_, &mini_placement_) || !GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTOPRIMARY), &mi)) return;
      if (IsZoomed(window_)) ShowWindow(window_, SW_RESTORE);
      const UINT dpi = GetDpiForWindow(window_);
      const double ratio = std::clamp(shape, 0.4, 2.5);
      const int width = MulDiv(ratio >= 1 ? 480 : 270, dpi, 96);
      RECT frame{0, 0, width, static_cast<LONG>(width / ratio)};
      AdjustWindowRectExForDpi(&frame, GetWindowLong(window_, GWL_STYLE), FALSE, GetWindowLong(window_, GWL_EXSTYLE), dpi);
      const int w = frame.right - frame.left, h = frame.bottom - frame.top, gap = MulDiv(16, dpi, 96);
      SetWindowPos(window_, HWND_TOPMOST, mi.rcWork.right - w - gap, mi.rcWork.bottom - h - gap, w, h, SWP_NOOWNERZORDER);
    } else {
      SetWindowPos(window_, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
      SetWindowPlacement(window_, &mini_placement_);
    }
    mini_ = on;
  }

  // Windows' own share window.
  void Share(std::vector<std::wstring> paths, Result r) {
    io_->Run([self = shared_from_this(), paths = std::move(paths), r] {
      std::vector<winrt::Windows::Storage::IStorageItem> files;
      try {
        for (const auto& p : paths) files.push_back(winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(p).get());
      } catch (const winrt::hresult_error&) {
        files.clear();  // moved or deleted meanwhile
      }
      self->Post([self, files, r] { r->Success(EncodableValue(self->ShowShare(files))); });
    });
  }

  bool ShowShare(const std::vector<winrt::Windows::Storage::IStorageItem>& files) {
    namespace dt = winrt::Windows::ApplicationModel::DataTransfer;
    if (files.empty()) return false;
    try {
      auto interop = winrt::get_activation_factory<dt::DataTransferManager, IDataTransferManagerInterop>();
      dt::DataTransferManager manager{nullptr};
      winrt::check_hresult(interop->GetForWindow(window_, winrt::guid_of<dt::DataTransferManager>(), winrt::put_abi(manager)));
      manager.DataRequested(share_token_);  // the files of the last time no longer apply
      share_token_ = manager.DataRequested([files](const auto&, const dt::DataRequestedEventArgs& args) {
        auto data = args.Request().Data();
        data.Properties().Title(files.front().Name());
        auto copy = files;
        data.SetStorageItems(winrt::single_threaded_vector(std::move(copy)));
      });
      return SUCCEEDED(interop->ShowShareUIForWindow(window_));
    } catch (const winrt::hresult_error&) {
      return false;
    }
  }

  // Windows Hello (PIN, fingerprint, face): "ok", "no", or "none" when it isn't set up.
  void ConfirmOwner(const std::wstring& why, Result r) {
    namespace ui = winrt::Windows::Security::Credentials::UI;
    slow_->Run([self = shared_from_this(), why, r] {
      bool ready = false;
      try {
        ready = ui::UserConsentVerifier::CheckAvailabilityAsync().get() == ui::UserConsentVerifierAvailability::Available;
      } catch (const winrt::hresult_error&) {
      }
      if (!ready) return self->Answer(r, EncodableValue("none"));
      self->Post([self, why, r] {
        using Asked = winrt::Windows::Foundation::IAsyncOperation<ui::UserConsentVerificationResult>;
        try {
          auto interop = winrt::get_activation_factory<ui::UserConsentVerifier, IUserConsentVerifierInterop>();
          const winrt::hstring text(why);
          Asked ask{nullptr};
          winrt::check_hresult(interop->RequestVerificationForWindowAsync(self->window_, static_cast<HSTRING>(winrt::get_abi(text)),
                                                                          winrt::guid_of<Asked>(), winrt::put_abi(ask)));
          ask.Completed([self, r](const Asked& op, winrt::Windows::Foundation::AsyncStatus status) {
            const bool yes = status == winrt::Windows::Foundation::AsyncStatus::Completed && op.GetResults() == ui::UserConsentVerificationResult::Verified;
            self->Answer(r, EncodableValue(yes ? "ok" : "no"));
          });
        } catch (const winrt::hresult_error&) {
          r->Success(EncodableValue("no"));  // not verified: the videos stay locked
        }
      });
    });
  }

  // Raymond Chen's borderless fullscreen: the window keeps its place to come back to.
  void SetFullscreen(bool on) {
    const LONG style = GetWindowLong(window_, GWL_STYLE);
    if (on && (style & WS_OVERLAPPEDWINDOW)) {
      MONITORINFO mi{sizeof(mi)};
      if (GetWindowPlacement(window_, &placement_) && GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTOPRIMARY), &mi)) {
        SetWindowLong(window_, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
        SetWindowPos(window_, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top, mi.rcMonitor.right - mi.rcMonitor.left,
                     mi.rcMonitor.bottom - mi.rcMonitor.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      }
    } else if (!on && !(style & WS_OVERLAPPEDWINDOW)) {
      SetWindowLong(window_, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
      SetWindowPlacement(window_, &placement_);
      SetWindowPos(window_, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    }
  }

  // Windows media controls: the media flyout, keyboard media keys, headset buttons, lock screen.
  void MediaUpdate(const flutter::MethodCall<EncodableValue>& call) {
    try {
      if (!smtc_) {
        auto interop = winrt::get_activation_factory<wm::SystemMediaTransportControls, ISystemMediaTransportControlsInterop>();
        winrt::check_hresult(interop->GetForWindow(window_, winrt::guid_of<wm::SystemMediaTransportControls>(), winrt::put_abi(smtc_)));
        smtc_.IsPlayEnabled(true);
        smtc_.IsPauseEnabled(true);
        smtc_.IsNextEnabled(true);
        smtc_.IsPreviousEnabled(true);
        smtc_.IsStopEnabled(true);
        std::weak_ptr<Device> weak = weak_from_this();
        smtc_.ButtonPressed([weak](const auto&, const wm::SystemMediaTransportControlsButtonPressedEventArgs& a) {
          const char* action = nullptr;
          switch (a.Button()) {
            case wm::SystemMediaTransportControlsButton::Play: action = "play"; break;
            case wm::SystemMediaTransportControlsButton::Pause: action = "pause"; break;
            case wm::SystemMediaTransportControlsButton::Next: action = "next"; break;
            case wm::SystemMediaTransportControlsButton::Previous: action = "prev"; break;
            case wm::SystemMediaTransportControlsButton::Stop: action = "stop"; break;
            default: return;
          }
          if (auto self = weak.lock()) self->SendAction(action, 0);
        });
        smtc_.PlaybackPositionChangeRequested([weak](const auto&, const wm::PlaybackPositionChangeRequestedEventArgs& a) {
          if (auto self = weak.lock()) self->SendAction("seek", a.RequestedPlaybackPosition().count() / 10000);
        });
      }
      smtc_.IsEnabled(true);
      const bool playing = BoolArg(call, "playing");
      smtc_.PlaybackStatus(playing ? wm::MediaPlaybackStatus::Playing : wm::MediaPlaybackStatus::Paused);
      const int64_t song = IntArg(call, "songId");
      auto updater = smtc_.DisplayUpdater();
      if (song != shown_song_) {
        shown_song_ = song;
        updater.Type(wm::MediaPlaybackType::Music);
        updater.MusicProperties().Title(winrt::to_hstring(StringArg(call, "title")));
        updater.MusicProperties().Artist(winrt::to_hstring(StringArg(call, "artist")));
        updater.Thumbnail(nullptr);
        updater.Update();
        auto path = PathFor(song);
        if (path.empty() && !StringArg(call, "uri").empty()) path = PathFromUri(StringArg(call, "uri"));
        auto smtc = smtc_;
        if (!path.empty()) {
          io_->Run([path, smtc, song, self = shared_from_this()] {  // the cover loads off the UI thread
            auto png = Picture(path, 512, 512);
            if (png.empty() || self->shown_song_ != song) return;
            winrt::Windows::Storage::Streams::InMemoryRandomAccessStream stream;
            winrt::Windows::Storage::Streams::DataWriter w(stream);
            w.WriteBytes(png);
            w.StoreAsync().get();
            w.DetachStream();
            stream.Seek(0);
            auto u = smtc.DisplayUpdater();
            u.Thumbnail(winrt::Windows::Storage::Streams::RandomAccessStreamReference::CreateFromStream(stream));
            u.Update();
          });
        }
      }
      wm::SystemMediaTransportControlsTimelineProperties t;
      const winrt::Windows::Foundation::TimeSpan end{IntArg(call, "durationMs") * 10000};
      t.StartTime(winrt::Windows::Foundation::TimeSpan{0});
      t.MinSeekTime(winrt::Windows::Foundation::TimeSpan{0});
      t.EndTime(end);
      t.MaxSeekTime(end);
      t.Position(winrt::Windows::Foundation::TimeSpan{IntArg(call, "positionMs") * 10000});
      smtc_.UpdateTimelineProperties(t);
    } catch (const winrt::hresult_error&) {
      // Media controls are a convenience: playback carries on without them.
    }
  }

  void SendAction(const std::string& action, int64_t positionMs) {
    Post([self = shared_from_this(), action, positionMs] {
      self->channel_->InvokeMethod("mediaAction", std::make_unique<EncodableValue>(EncodableMap{
                                                      {"action", action},
                                                      {"position", positionMs},
                                                  }));
    });
  }

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  std::mutex m_;
  std::deque<std::function<void()>> pending_;
  std::mutex ids_m_;
  std::map<int64_t, std::wstring> paths_;
  std::unique_ptr<Worker> io_ = std::make_unique<Worker>();
  std::unique_ptr<Worker> scan_ = std::make_unique<Worker>();  // the long drive search, so thumbnails never wait behind it
  std::unique_ptr<Worker> analyser_ = std::make_unique<Worker>();
  std::unique_ptr<Worker> slow_ = std::make_unique<Worker>();
  std::unique_ptr<Worker> preview_ = std::make_unique<Worker>();
  Previewer previewer_;  // only touched on preview_
  std::optional<EncodableMap> waiting_;  // a handed-over file the app wasn't ready for yet (UI thread only)
  wm::SystemMediaTransportControls smtc_{nullptr};
  std::atomic<int64_t> shown_song_{-1};
  std::atomic<int> wanted_brightness_{-1};
  std::atomic<int> original_brightness_{-1};
  std::atomic<bool> brightness_busy_{false};
  WINDOWPLACEMENT placement_{sizeof(WINDOWPLACEMENT)};
  WINDOWPLACEMENT mini_placement_{sizeof(WINDOWPLACEMENT)};
  bool mini_ = false;
  winrt::event_token share_token_{};
};

std::shared_ptr<Device> g_device;

}  // namespace

void RegisterDeviceChannel(flutter::BinaryMessenger* messenger, HWND window) {
  g_device = std::make_shared<Device>(messenger, window);
  g_device->Start();
  DragAcceptFiles(window, TRUE);  // files dropped on the window open like "Open with"
}

bool HandleDeviceMessage(UINT message, WPARAM wparam, LPARAM lparam) {
  if (!g_device) return false;
  if (message == WM_DROPFILES) {
    // shortcut: only the first file is taken; send the whole list when dropping a queue is wanted
    const auto drop = reinterpret_cast<HDROP>(wparam);
    std::wstring path(DragQueryFileW(drop, 0, nullptr, 0), L'\0');
    DragQueryFileW(drop, 0, path.data(), static_cast<UINT>(path.size() + 1));
    DragFinish(drop);
    if (!path.empty()) g_device->Opened(path);
    return true;
  }
  if (message == kRunPending) {
    g_device->RunPending();
    return true;
  }
  if (message == WM_COPYDATA) {
    const auto* cd = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (!cd || cd->dwData != kOpenFileMessage || !cd->lpData) return false;
    const auto* text = static_cast<const wchar_t*>(cd->lpData);
    g_device->Opened(std::wstring(text, wcsnlen(text, cd->cbData / sizeof(wchar_t))));
    return true;
  }
  return false;
}

void ShutdownDeviceChannel() {
  if (g_device) g_device->Shutdown();
  g_device.reset();
}
