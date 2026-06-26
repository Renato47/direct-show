unit uSampleGrabberCB;

interface

uses
  System.SyncObjs, System.SysUtils,
  Winapi.DirectShow9,
  Vcl.Graphics;

type
  TSampleGrabberCB = class(TInterfacedObject, ISampleGrabberCB)
  private
    fCritical: TCriticalSection;
    fBuffer: TBytes;

    procedure convertBitmapAsJPEG(bmp: TBitmap; const fileName: string);
  public
    width: integer;
    height: integer;

    constructor Create;
    destructor Destroy; override;

    function sampleCB(sampleTime: double; pSample: IMediaSample): HRESULT; stdcall;

    function bufferCB(sampleTime: double; pBuffer: PByte; bufferLen: longint): HRESULT; stdcall;

    procedure saveBitmapAsJPEG(const fileName: string);
    procedure saveJPEG(const fileName: string);

    function hasFrame: boolean;
  end;

implementation

uses
  System.Classes,
  Vcl.Imaging.jpeg;

function TSampleGrabberCB.bufferCB(sampleTime: double; pBuffer: PByte; bufferLen: integer): HRESULT;
begin
  fCritical.enter;

  try
    if length(fBuffer) <> bufferLen then
      setLength(fBuffer, bufferLen);

    move(pBuffer^, fBuffer[0], bufferLen);
  finally
    fCritical.leave;
  end;

  result := S_OK;
end;

constructor TSampleGrabberCB.Create;
begin
  inherited Create;
  fCritical := TCriticalSection.Create;
  height := 0;
  width := 0;
end;

destructor TSampleGrabberCB.Destroy;
begin
  fCritical.free;
  inherited;
end;

function TSampleGrabberCB.hasFrame: boolean;
begin
  fCritical.enter;

  try
    result := length(fBuffer) > 0;
  finally
    fCritical.leave;
  end;
end;

function TSampleGrabberCB.sampleCB(sampleTime: double; pSample: IMediaSample): HRESULT;
begin
  result := S_OK;
end;

procedure TSampleGrabberCB.convertBitmapAsJPEG(bmp: TBitmap; const fileName: string);
var
  jpg: TJPEGImage;
begin
  jpg := TJPEGImage.Create;

  try
    jpg.assign(bmp);
    jpg.compressionQuality := 90;
    jpg.saveToFile(fileName);
  finally
    jpg.free;
  end;
end;

procedure TSampleGrabberCB.saveBitmapAsJPEG(const fileName: string);
var
  bmp: TBitmap;
  Y: integer;
  src: PByte;
  localBuffer: TBytes;
begin
  fCritical.enter;

  try
    if length(fBuffer) = 0 then
      exit;

    localBuffer := copy(fBuffer);
  finally
    fCritical.leave;
  end;

  bmp := TBitmap.Create;

  try
    bmp.pixelFormat := pf24bit;

    bmp.setSize(width, height);

    src := @localBuffer[0];

    for Y := 0 to pred(height) do begin
      move(src^, bmp.scanLine[height - Y - 1]^, width * 3);

      Inc(src, width * 3);
    end;

    convertBitmapAsJPEG(bmp, fileName);
  finally
    bmp.free;
  end;
end;

procedure TSampleGrabberCB.saveJPEG(const fileName: string);
var
  FS: TFileStream;
  localBuffer: TBytes;
begin
  fCritical.enter;

  try
    localBuffer := copy(fBuffer);
  finally
    fCritical.leave;
  end;

  if length(localBuffer) < 4 then
    exit;

  if (localBuffer[0] <> $FF) or (localBuffer[1] <> $D8) then
    raise Exception.Create('Buffer não contém JPEG');

  FS := TFileStream.Create(fileName, fmCreate);

  try
    FS.writeBuffer(localBuffer[0], length(localBuffer));
  finally
    FS.free;
  end;
end;

end.
