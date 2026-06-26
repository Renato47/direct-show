unit uDirectShow;

interface

uses
  Winapi.Windows, Winapi.DirectShow9, Winapi.ActiveX,
  System.Classes,
  Vcl.Controls,
  uSampleGrabberCB;

type
  IDirectShow = interface
    procedure connect(deviceIndex: integer);
    procedure disconnect;

    procedure fillDeviceList(list: TStrings);
    procedure fillResolutionList(list: TStrings);

    procedure changeResolution(width: integer; height: integer; mediaSubType: string);
    procedure changeResolutionByIndex(index: integer);
    function capture(fileName: string): boolean;

    function width: integer;
    function height: integer;
    function subTypeName: string;
    function FPS: integer;
  end;

  TCameraInfo = record
    name: string;
    moniker: IMoniker;
  end;

  TVideoFormatInfo = record
    width: integer;
    height: integer;
    FPS: integer;
    subType: TGUID;

    function subTypeName: string;
    function equals(const b: TVideoFormatInfo): boolean;
  end;

  TDirectShow = class(TInterfacedObject, IDirectShow)
  private
    fDisplayControl: TWinControl;
    fComInitialized: boolean;

    fCurrentMoniker: IMoniker;
    fCurrentMediaType: TAMMediaType;
    fCurrentVFI: TVideoFormatInfo;

    fGraphBuilder: IGraphBuilder;
    fCaptureBuilder: ICaptureGraphBuilder2;
    fVideoWindow: IVideoWindow;
    fMediaControl: IMediaControl;

    fSampleGrabber: ISampleGrabber;
    fGrabberFilter: IBaseFilter;
    fGrabberCB: TSampleGrabberCB;

    fCameraFilter: IBaseFilter;
    fStreamConfig: IAMStreamConfig;

    fCameras: array of TCameraInfo;
    function getFirstMonikerCamera: IMoniker;

    procedure startCamera;

    procedure deleteMediaType(pmt: PAMMediaType);
    procedure freeMediaType(var mt: TAMMediaType);
    function readVideoFormat(const mt: TAMMediaType; out info: TVideoFormatInfo): boolean;
  public
    constructor Create;
    destructor Destroy; override;
    class function New(control: TWinControl): IDirectShow;

    procedure connect(deviceIndex: integer);
    procedure disconnect;

    procedure fillDeviceList(list: TStrings);
    procedure fillResolutionList(list: TStrings);

    procedure changeResolution(width: integer; height: integer; subTypeName: string);
    procedure changeResolutionByIndex(index: integer);
    function capture(fileName: string): boolean;

    function width: integer;
    function height: integer;
    function subTypeName: string;
    function FPS: integer;
  end;

implementation

uses
  System.SysUtils, System.Win.ComObj;

procedure copyMediaType(out dest: TAMMediaType; const src: TAMMediaType);
begin
  zeroMemory(@dest, sizeOf(dest));

  dest := src;

  if src.cbFormat > 0 then begin
    dest.pbFormat := coTaskMemAlloc(src.cbFormat);

    if dest.pbFormat = nil then
      raise EOutOfMemory.Create('Erro ao alocar memória para MediaType');

    move(src.pbFormat^, dest.pbFormat^, src.cbFormat);
  end;

  if dest.pUnk <> nil then
    dest.pUnk._AddRef;
end;

function TDirectShow.capture(fileName: string): boolean;
begin
  if not assigned(fGrabberCB) then
    exit(false);

  if not fGrabberCB.hasFrame then
    exit(false);

  if IsEqualGUID(fCurrentMediaType.subType, MEDIASUBTYPE_MJPG) then
    fGrabberCB.saveJPEG(fileName)
  else
    fGrabberCB.saveBitmapAsJPEG(fileName);

  result := true;
end;

procedure TDirectShow.changeResolution(width, height: integer; subTypeName: string);
var
  count, size, nConfig: integer;
  mediaType: PAMMediaType;
  caps: PVideoStreamConfigCaps;
  vfi: TVideoFormatInfo;
begin
  if fStreamConfig = nil then
    raise Exception.Create('Câmera não conectada.');

  oleCheck(fStreamConfig.getNumberOfCapabilities(count, size));

  if size <> sizeOf(TVideoStreamConfigCaps) then
    raise Exception.Create('Driver retornou tamanho inválido.');

  getMem(caps, size);

  try
    for nConfig := 0 to pred(count) do begin
      oleCheck(fStreamConfig.getStreamCaps(nConfig, mediaType, caps^));

      try
        if not readVideoFormat(mediaType^, vfi) then
          continue;

        if (vfi.width = width) and (vfi.height = height) and (vfi.subTypeName = subTypeName) then begin
          changeResolutionByIndex(nConfig);
          exit;
        end;
      finally
        deleteMediaType(mediaType);
      end;
    end;
  finally
    freeMem(caps);
  end;

  raise Exception.CreateFmt('Resolução %dx%d não encontrada', [width, height]);
end;

procedure TDirectShow.changeResolutionByIndex(index: integer);
var
  count, size: integer;
  newMediaType: PAMMediaType;
  caps: PVideoStreamConfigCaps;
  new_vfi: TVideoFormatInfo;
begin
  if fStreamConfig = nil then
    raise Exception.Create('Câmera não conectada.');

  oleCheck(fStreamConfig.getNumberOfCapabilities(count, size));

  if size <> sizeOf(TVideoStreamConfigCaps) then
    raise Exception.Create('Driver retornou tamanho inválido.');

  getMem(caps, size);

  try
    if index > pred(count) then
      raise Exception.Create('Resolução não encontrada para indice ' + index.toString);

    oleCheck(fStreamConfig.getStreamCaps(index, newMediaType, caps^));

    try
      if not readVideoFormat(newMediaType^, new_vfi) then
        raise Exception.Create('Formato de vídeo inválido');

      if not new_vfi.equals(fCurrentVFI) then begin
        disconnect;

        freeMediaType(fCurrentMediaType);
        copyMediaType(fCurrentMediaType, newMediaType^);

        if not readVideoFormat(fCurrentMediaType, fCurrentVFI) then
          raise Exception.Create('Formato de vídeo inválido');

        startCamera;
      end;

    finally
      deleteMediaType(newMediaType);
    end;
  finally
    freeMem(caps);
  end;
end;

procedure TDirectShow.connect(deviceIndex: integer);
begin
  disconnect;

  if deviceIndex < 0 then
    fCurrentMoniker := getFirstMonikerCamera
  else begin
    if deviceIndex >= length(fCameras) then
      raise Exception.Create('Dispositivo inválido');

    fCurrentMoniker := fCameras[deviceIndex].moniker;
  end;

  freeMediaType(fCurrentMediaType);
  fCurrentMediaType.majortype := MEDIATYPE_Video;

  startCamera;
end;

constructor TDirectShow.Create;
var
  hr: integer;
begin
  inherited;

  hr := coInitializeEx(nil, COINIT_APARTMENTTHREADED);

  if (hr <> S_OK) and (hr <> S_FALSE) then
    oleCheck(hr);

  fComInitialized := true;

  zeroMemory(@fCurrentMediaType, sizeOf(fCurrentMediaType));
  zeroMemory(@fCurrentVFI, sizeOf(fCurrentVFI));

  fCurrentMoniker := nil;
end;

procedure TDirectShow.deleteMediaType(pmt: PAMMediaType);
begin
  if pmt = nil then
    exit;

  if pmt.cbFormat <> 0 then
    coTaskMemFree(pmt.pbFormat);

  if pmt.pUnk <> nil then
    pmt.pUnk._Release;

  coTaskMemFree(pmt);
end;

destructor TDirectShow.Destroy;
begin
  disconnect;

  if fComInitialized then
    coUninitialize;

  inherited;
end;

procedure TDirectShow.disconnect;
begin
  if assigned(fSampleGrabber) then
    fSampleGrabber.setCallback(nil, 0);

  if assigned(fMediaControl) then
    fMediaControl.stop;

  if assigned(fVideoWindow) then begin
    fVideoWindow.put_Visible(false);
    fVideoWindow.put_Owner(0);
  end;

  fVideoWindow := nil;
  fMediaControl := nil;
  fCaptureBuilder := nil;
  fGraphBuilder := nil;
  fSampleGrabber := nil;
  fGrabberFilter := nil;
  fGrabberCB := nil;
  fStreamConfig := nil;
  fCameraFilter := nil;

  freeMediaType(fCurrentMediaType);
  fillChar(fCurrentVFI, sizeOf(fCurrentVFI), 0);
end;

procedure TDirectShow.fillDeviceList(list: TStrings);
var
  devEnum: ICreateDevEnum;
  enumMoniker: IEnumMoniker;
  moniker: IMoniker;
  fetched: PLongint;

  propBag: IPropertyBag;
  value: oleVariant;

  count: integer;
begin
  list.clear;
  finalize(fCameras);

  oleCheck(
    coCreateInstance(
      CLSID_SystemDeviceEnum,
      nil,
      CLSCTX_INPROC_SERVER,
      IID_ICreateDevEnum,
      devEnum
      )
    );

  if devEnum.createClassEnumerator(CLSID_VideoInputDeviceCategory, enumMoniker, 0) <> S_OK then
    exit;

  count := 0;

  fetched := nil;

  while enumMoniker.Next(1, moniker, fetched) = S_OK do begin
    oleCheck(moniker.bindToStorage(nil, nil, IPropertyBag, propBag));

    propBag.read('FriendlyName', value, nil);

    setLength(fCameras, count + 1);

    fCameras[count].name := value;
    fCameras[count].moniker := moniker;

    list.add(value);

    inc(count);
  end;
end;

procedure TDirectShow.fillResolutionList(list: TStrings);
var
  count, size, nConfig: integer;
  mediaType: PAMMediaType;
  caps: PVideoStreamConfigCaps;
  vfi: TVideoFormatInfo;
begin
  if fStreamConfig = nil then
    raise Exception.Create('Câmera não conectada.');

  oleCheck(fStreamConfig.getNumberOfCapabilities(count, size));

  if size <> sizeOf(TVideoStreamConfigCaps) then
    raise Exception.Create('Driver retornou tamanho inválido.');

  getMem(caps, size);

  list.clear;

  try
    for nConfig := 0 to pred(count) do begin
      oleCheck(fStreamConfig.getStreamCaps(nConfig, mediaType, caps^));

      try
        if readVideoFormat(mediaType^, vfi) then
          list.add(vfi.width.toString + 'x' + vfi.height.toString + ' ' + vfi.subTypeName + ' ' +
              vfi.FPS.toString + 'fps');
      finally
        deleteMediaType(mediaType);
      end;
    end;
  finally
    freeMem(caps);
  end;
end;

function TDirectShow.FPS: integer;
begin
  result := fCurrentVFI.FPS;
end;

procedure TDirectShow.freeMediaType(var mt: TAMMediaType);
begin
  if mt.cbFormat <> 0 then begin
    coTaskMemFree(mt.pbFormat);
    mt.pbFormat := nil;
    mt.cbFormat := 0;
  end;

  if mt.pUnk <> nil then begin
    mt.pUnk._Release;
    mt.pUnk := nil;
  end;

  zeroMemory(@mt, sizeOf(mt));
end;

function TDirectShow.getFirstMonikerCamera: IMoniker;
var
  devEnum: ICreateDevEnum;
  enumMoniker: IEnumMoniker;
  moniker: IMoniker;
  fetched: PLongint; //ULONG;
begin
  oleCheck(
    coCreateInstance(
      CLSID_SystemDeviceEnum,
      nil,
      CLSCTX_INPROC_SERVER,
      ICreateDevEnum,
      devEnum
      )
    );

  if devEnum.createClassEnumerator(CLSID_VideoInputDeviceCategory, enumMoniker, 0) <> S_OK then
    raise Exception.Create('Erro ao criar class enumerator');

  fetched := nil;

  if enumMoniker.Next(1, moniker, fetched) <> S_OK then
    raise Exception.Create('Erro dispositivo não encontrado');

  result := moniker;
end;

function TDirectShow.height: integer;
begin
  result := fCurrentVFI.height;
end;

class function TDirectShow.New(control: TWinControl): IDirectShow;
begin
  result := TDirectShow.Create;
  TDirectShow(result).fDisplayControl := control;
end;

function TDirectShow.readVideoFormat(const mt: TAMMediaType; out info: TVideoFormatInfo): boolean;
var
  vih: PVideoInfoHeader;
  vih2: PVideoInfoHeader2;
begin
  if mt.pbFormat = nil then
    exit(false);

  info.subType := mt.subType;

  if mt.formattype = FORMAT_VideoInfo then begin
    vih := PVideoInfoHeader(mt.pbFormat);

    info.width := vih.bmiHeader.biWidth;
    info.height := abs(vih.bmiHeader.biHeight);

    if vih.AvgTimePerFrame > 0 then
      info.FPS := round(10000000 / vih.AvgTimePerFrame)
    else
      info.FPS := 0;

    result := true;
  end
  else if mt.formattype = FORMAT_VideoInfo2 then begin
    vih2 := PVideoInfoHeader2(mt.pbFormat);

    info.width := vih2.bmiHeader.biWidth;
    info.height := abs(vih2.bmiHeader.biHeight);

    if vih2.AvgTimePerFrame > 0 then
      info.FPS := round(10000000 / vih2.AvgTimePerFrame)
    else
      info.FPS := 0;

    result := true;
  end
  else
    result := false;
end;

procedure TDirectShow.startCamera;
begin
  if fDisplayControl = nil then
    raise Exception.Create('DisplayControl não informado.');

  if fCurrentMoniker = nil then
    raise Exception.Create('Nenhuma câmera selecionada.');

  try
    oleCheck(coCreateInstance(CLSID_FilterGraph, nil, CLSCTX_INPROC_SERVER, IID_IGraphBuilder, fGraphBuilder));

    oleCheck(
      coCreateInstance(
        CLSID_CaptureGraphBuilder2,
        nil,
        CLSCTX_INPROC_SERVER,
        IID_ICaptureGraphBuilder2,
        fCaptureBuilder
        )
      );

    fCaptureBuilder.setFiltergraph(fGraphBuilder);

    oleCheck(fCurrentMoniker.bindToObject(nil, nil, IID_IBaseFilter, fCameraFilter));

    oleCheck(fGraphBuilder.addFilter(fCameraFilter, 'Camera'));

    oleCheck(coCreateInstance(CLSID_SampleGrabber, nil, CLSCTX_INPROC_SERVER, IID_IBaseFilter, fGrabberFilter));
    fSampleGrabber := fGrabberFilter as ISampleGrabber;

    if fCurrentMediaType.pbFormat <> nil then
      oleCheck(fSampleGrabber.setMediaType(fCurrentMediaType));

    fSampleGrabber.setBufferSamples(true);

    fGrabberCB := TSampleGrabberCB.Create;
    fSampleGrabber.setCallback(fGrabberCB, 1);

    fGraphBuilder.addFilter(fGrabberFilter, 'Grabber');

    oleCheck(
      fCaptureBuilder.findInterface(
        @PIN_CATEGORY_CAPTURE,
        @MEDIATYPE_Video,
        fCameraFilter,
        IID_IAMStreamConfig,
        fStreamConfig
        )
      );

    oleCheck(fCaptureBuilder.renderStream(@PIN_CATEGORY_PREVIEW, @MEDIATYPE_Video, fCameraFilter, fGrabberFilter, nil));

    fVideoWindow := fGraphBuilder as IVideoWindow;
    fVideoWindow.put_Owner(fDisplayControl.handle);
    fVideoWindow.put_WindowStyle(WS_CHILD or WS_VISIBLE { or WS_CLIPSIBLINGS } );

    fVideoWindow.SetWindowPosition(
      fDisplayControl.clientRect.left,
      fDisplayControl.clientRect.top,
      fDisplayControl.clientRect.width,
      fDisplayControl.clientRect.height);

    freeMediaType(fCurrentMediaType);
    oleCheck(fSampleGrabber.getConnectedMediaType(fCurrentMediaType));

    if fCurrentMediaType.pbFormat = nil then
      raise Exception.Create('Formato inválido.');

    if not readVideoFormat(fCurrentMediaType, fCurrentVFI) then
      raise Exception.Create('Formato de vídeo não suportado');

    fGrabberCB.width := fCurrentVFI.width;
    fGrabberCB.height := fCurrentVFI.height;

    fMediaControl := fGraphBuilder as IMediaControl;
    oleCheck(fMediaControl.run);
  except
    disconnect;
    raise;
  end;
end;

function TDirectShow.subTypeName: string;
begin
  result := fCurrentVFI.subTypeName;
end;

function TDirectShow.width: integer;
begin
  result := fCurrentVFI.width;
end;

function TVideoFormatInfo.equals(const b: TVideoFormatInfo): boolean;
begin
  result := (self.width = b.width) 
    and (self.height = b.height) 
    and (self.FPS = b.FPS)
    and (IsEqualGUID(self.subType, b.subType));
end;

function TVideoFormatInfo.subTypeName: string;
begin
  if IsEqualGUID(subType, MEDIASUBTYPE_MJPG) then
    result := 'MJPG'
  else if IsEqualGUID(subType, MEDIASUBTYPE_RGB24) then
    result := 'RGB24'
  else if IsEqualGUID(subType, MEDIASUBTYPE_YUY2) then
    result := 'YUY2'
  else if IsEqualGUID(subType, MEDIASUBTYPE_UYVY) then
    result := 'UYVY'
  else
    result := GUIDToString(subType);
end;

end.
