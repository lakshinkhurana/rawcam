import SwiftUI
@preconcurrency import AVFoundation
import Photos
import UIKit
import ImageIO
import CoreMotion

@MainActor
final class LevelModel:ObservableObject{
private let motion=CMMotionManager()
private let haptic=UIImpactFeedbackGenerator(style:.medium)
@Published var angle:Double=0
@Published var isLevel=false
@Published var opacity:Double=0

func start(){
guard motion.isDeviceMotionAvailable else {return}
motion.deviceMotionUpdateInterval=1.0/30.0
motion.startDeviceMotionUpdates(to:.main){[weak self] d,_ in
guard let self,let d else {return}
let gx=d.gravity.x
let gy=d.gravity.y
let gz=d.gravity.z
if(abs(gz)>0.85){
if(self.opacity != 0){self.opacity=0}
return
}
let a=atan2(gx,-gy)*(180.0 / .pi)
var dev:Double=0
if(abs(gx)>abs(gy)){
dev = (gx>0) ? (a-90.0) : (a+90.0)
}else{
dev = (gy<0) ? a : (a>0 ? a-180.0 : a+180.0)
}
if(abs(dev)<14.0){
let leveled=abs(dev)<0.75
if(leveled && !self.isLevel){self.haptic.impactOccurred()}
self.isLevel=leveled
self.angle = -dev
self.opacity=1.0
}else{
if(self.opacity != 0){
self.opacity=0
self.isLevel=false
}
}
}
}
func stop(){
motion.stopDeviceMotionUpdates()
}
}

struct CapturedItem:Identifiable,Equatable{
let id=UUID()
let url:URL
let thumb:UIImage
let full:UIImage
}

@MainActor
final class CameraModel:NSObject,ObservableObject{
nonisolated let session=AVCaptureSession()
nonisolated let photoOutput=AVCapturePhotoOutput()
nonisolated let movieOutput=AVCaptureMovieFileOutput()
private let sessionQueue=DispatchQueue(label:"com.lakshin05.RawCam.sessionQueue")

@Published var isReady=false
@Published var captured=false
@Published var isVideoMode=false
@Published var isRecording=false
@Published var zoomFactor:CGFloat=1.0
@Published var activeZoomLabel:String="1x"
@Published var aspectRatio:String="4:3"
@Published var latestThumb:UIImage?
@Published var latestFull:UIImage?
@Published var latestDNGURL:URL?
@Published var capturedItems:[CapturedItem]=[]
@Published var currentGalleryIndex:Int=0
@Published var showGallery=false
@Published var showGrid=true
@Published var showLevel=true
@Published var focusPoint:CGPoint?
@Published var showFocusReticle=false
@Published var isManualExposure=false
@Published var currentISO:Float=100
@Published var currentDuration:Double=0.02
@Published var currentAperture:Float=1.8
@Published var currentWB:Float=5000
@Published var isManualWB=false
@Published var minISO:Float=50
@Published var maxISO:Float=2000
@Published var minDuration:Double=0.0001
@Published var maxDuration:Double=0.5

@Published var hasUltraWide=false
@Published var hasTelephoto=false
var ultraWideDev:AVCaptureDevice?
var wideDev:AVCaptureDevice?
var teleDev:AVCaptureDevice?
var currentDevice:AVCaptureDevice?
private var currentInput:AVCaptureDeviceInput?
private var audioInput:AVCaptureDeviceInput?
@Published var isCapturing=false
private let shutterHaptic=UIImpactFeedbackGenerator(style:.rigid)
private var photoDelegates:[CaptureDelegate]=[]
private var movieDelegate:MovieDelegate?
var onLensTransition:((Bool)->Void)?
private var isReconfiguringSession=false
private let focusHaptic=UIImpactFeedbackGenerator(style:.light)
private var isoObserver:NSKeyValueObservation?
private var durationObserver:NSKeyValueObservation?
private var wbObserver:NSKeyValueObservation?

var currentCapturedItem:CapturedItem?{
guard !capturedItems.isEmpty,currentGalleryIndex>=0,currentGalleryIndex<capturedItems.count else {return nil}
return capturedItems[currentGalleryIndex]
}

var currentTotalZoom:Double{
guard let dev=currentDevice else {return Double(zoomFactor)}
if(dev.deviceType == .builtInUltraWideCamera){
return Double(zoomFactor)*0.5
}else if(dev.deviceType == .builtInTelephotoCamera){
return Double(zoomFactor)*5.0
}else{
return Double(zoomFactor)
}
}

var currentDisplayZoomText:String{
let z=currentTotalZoom
if(abs(z - round(z)) < 0.08){
if(z < 0.8){return ".5"}
return "\(Int(round(z)))x"
}
return String(format:"%.1fx",z)
}

func snapToNearestIntegerZoom(){
let z=currentTotalZoom
let nearest=max(1,Int(round(z)))
if(nearest <= 1){
setPresetZoom("1x")
}else if(nearest == 2){
setPresetZoom("2x")
}else if(nearest == 5 && hasTelephoto){
setPresetZoom("5x")
}else{
setPresetZoom("\(nearest)x")
}
}

var activeLensName:String{
guard let dev=currentDevice else {return "WIDE"}
switch dev.deviceType{
case .builtInUltraWideCamera:return "ULTRA WIDE"
case .builtInTelephotoCamera:return "TELEPHOTO"
default:return "WIDE"
}
}

nonisolated private static func configureConnectionOrientation(_ conn:AVCaptureConnection?){
guard let conn else {return}
if conn.isVideoRotationAngleSupported(90){conn.videoRotationAngle=90}
}

override init(){
super.init()
checkPerms()
}

func checkPerms(){
AVCaptureDevice.requestAccess(for:.video){g in
if(g){
PHPhotoLibrary.requestAuthorization(for:.addOnly){_ in
Task{@MainActor [self] in self.setup()}
}
}
}
}

func setup(){
discoverDevices()
guard let dev=wideDev ?? AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back) else {return}
currentDevice=dev
updateDeviceInfo(dev)
loadExistingSessionPhotos()
sessionQueue.async{[weak self] in
guard let self else {return}
self.session.beginConfiguration()
self.session.sessionPreset = .photo
var newInput:AVCaptureDeviceInput?
if let inDev=try? AVCaptureDeviceInput(device:dev),self.session.canAddInput(inDev){
self.session.addInput(inDev)
newInput=inDev
}
if(self.session.canAddOutput(self.photoOutput)){
self.session.addOutput(self.photoOutput)
if(self.photoOutput.isAppleProRAWSupported){
self.photoOutput.isAppleProRAWEnabled=false
}
self.photoOutput.maxPhotoQualityPrioritization = .speed
}
self.session.commitConfiguration()
CameraModel.configureConnectionOrientation(self.photoOutput.connection(with:.video))
self.session.startRunning()
DispatchQueue.main.async{[weak self] in
if let newInput=newInput{self?.currentInput=newInput}
self?.isReady=true
}
}
}

func loadExistingSessionPhotos(){
guard let files=try? FileManager.default.contentsOfDirectory(atPath:NSTemporaryDirectory()) else {return}
let dngs=files.filter{$0.hasPrefix("RawCam_") && $0.hasSuffix(".dng")}.sorted()
for f in dngs{
let u=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent(f)
if let d=try? Data(contentsOf:u),let thumb=CaptureDelegate.makeImage(d,maxSize:180),let full=CaptureDelegate.makeImage(d,maxSize:3200){
let item=CapturedItem(url:u,thumb:thumb,full:full)
capturedItems.append(item)
}
}
if let last=capturedItems.last{
latestThumb=last.thumb
latestFull=last.full
latestDNGURL=last.url
currentGalleryIndex=capturedItems.count - 1
}
}

func startObservingDevice(_ dev:AVCaptureDevice){
isoObserver?.invalidate()
durationObserver?.invalidate()
wbObserver?.invalidate()
isoObserver=dev.observe(\.iso,options:[.new]){[weak self] d,_ in
DispatchQueue.main.async{
guard let self, !self.isManualExposure else {return}
let val=d.iso
if(abs(self.currentISO - val) > 1.0){
self.currentISO=val
}
}
}
durationObserver=dev.observe(\.exposureDuration,options:[.new]){[weak self] d,_ in
DispatchQueue.main.async{
guard let self, !self.isManualExposure else {return}
let val=d.exposureDuration.seconds
if(abs(self.currentDuration - val) > 0.0005){
self.currentDuration=val
}
}
}
wbObserver=dev.observe(\.deviceWhiteBalanceGains,options:[.new]){[weak self] d,_ in
DispatchQueue.main.async{
guard let self, !self.isManualWB else {return}
let tt=d.temperatureAndTintValues(for:d.deviceWhiteBalanceGains)
let k=tt.temperature
if(k >= 2500 && k <= 8000 && abs(self.currentWB - k) > 25.0){
self.currentWB=k
}
}
}
}

func focusAndExpose(viewPoint:CGPoint,devicePoint:CGPoint){
focusHaptic.impactOccurred()
focusPoint=viewPoint
showFocusReticle=true
guard let dev=currentDevice else {return}
sessionQueue.async{
do{
try dev.lockForConfiguration()
if(dev.isFocusPointOfInterestSupported){
dev.focusPointOfInterest=devicePoint
}
if(dev.isFocusModeSupported(.autoFocus)){
dev.focusMode = .autoFocus
}
if(dev.isExposurePointOfInterestSupported){
dev.exposurePointOfInterest=devicePoint
}
if(dev.isExposureModeSupported(.autoExpose)){
dev.exposureMode = .autoExpose
}
dev.unlockForConfiguration()
}catch{}
}
DispatchQueue.main.asyncAfter(deadline:.now()+1.5){[weak self] in
if(self?.focusPoint == viewPoint){
withAnimation(.easeOut(duration:0.3)){
self?.showFocusReticle=false
}
}
}
}

func discoverDevices(){
let disc=AVCaptureDevice.DiscoverySession(
deviceTypes:[.builtInUltraWideCamera,.builtInWideAngleCamera,.builtInTelephotoCamera],
mediaType:.video,position:.back
)
for d in disc.devices{
if(d.deviceType == .builtInUltraWideCamera){ultraWideDev=d;hasUltraWide=true}
else if(d.deviceType == .builtInWideAngleCamera){wideDev=d}
else if(d.deviceType == .builtInTelephotoCamera){teleDev=d;hasTelephoto=true}
}
}

func updateDeviceInfo(_ dev:AVCaptureDevice){
minISO=dev.activeFormat.minISO
maxISO=min(dev.activeFormat.maxISO,3200)
minDuration=max(dev.activeFormat.minExposureDuration.seconds,0.0001)
maxDuration=min(dev.activeFormat.maxExposureDuration.seconds,0.5)
currentISO=dev.iso
currentDuration=dev.exposureDuration.seconds
currentAperture=dev.lensAperture
startObservingDevice(dev)
}

func setZoomPinch(scale:CGFloat){
guard let dev=currentDevice, !isReconfiguringSession else {return}
let maxSafeZoom:CGFloat=10.0
let target=max(0.4,min(dev.videoZoomFactor*scale,min(dev.activeFormat.videoMaxZoomFactor,maxSafeZoom)))

if(dev.deviceType == .builtInUltraWideCamera){
if(target >= 1.95 && scale > 1.0){
if wideDev != nil{setPresetZoom("1x");return}
}
}else if(dev.deviceType == .builtInWideAngleCamera){
if(target <= 0.92 && scale < 1.0 && hasUltraWide){
setPresetZoom(".5");return
}else if(target >= 4.8 && scale > 1.0 && hasTelephoto){
setPresetZoom("5x");return
}
}else if(dev.deviceType == .builtInTelephotoCamera){
if(target <= 0.95 && scale < 1.0){
setPresetZoom("2x");return
}
}
let clamped=max(1.0,min(target,maxSafeZoom))
zoomFactor=clamped
updateZoomLabel()
sessionQueue.async{
do{
try dev.lockForConfiguration()
dev.videoZoomFactor=clamped
dev.unlockForConfiguration()
}catch{}
}
}

func setPresetZoom(_ label:String){
let oldLabel=activeZoomLabel
activeZoomLabel=label
switch label{
case ".5":
if let dev=ultraWideDev{
if(currentDevice != dev){onLensTransition?(false)}
switchTo(dev,zoom:1.0)
}
case "1x":
if let dev=wideDev{
if(currentDevice != dev){onLensTransition?(oldLabel==".5")}
switchTo(dev,zoom:1.0)
}
case "2x":
if let dev=wideDev{
if(currentDevice != dev){onLensTransition?(oldLabel==".5")}
switchTo(dev,zoom:2.0)
}
case "5x":
if let dev=teleDev{
if(currentDevice != dev){onLensTransition?(true)}
switchTo(dev,zoom:1.0)
}else if let dev=wideDev{
switchTo(dev,zoom:5.0)
}
case "10x":
if let dev=teleDev{
if(currentDevice != dev){onLensTransition?(true)}
switchTo(dev,zoom:2.0)
}else if let dev=wideDev{
switchTo(dev,zoom:10.0)
}
default:
if label.hasSuffix("x"), let val=Double(label.dropLast()){
if val >= 5.0 && hasTelephoto, let dev=teleDev{
if(currentDevice != dev){onLensTransition?(true)}
switchTo(dev,zoom:CGFloat(val) / 5.0)
}else if let dev=wideDev{
switchTo(dev,zoom:CGFloat(val))
}
}
}
}

private func switchTo(_ dev:AVCaptureDevice,zoom:CGFloat){
if(currentDevice == dev){
zoomFactor=zoom
updateZoomLabel()
sessionQueue.async{
do{
try dev.lockForConfiguration()
let clamped=min(max(zoom,1.0),dev.activeFormat.videoMaxZoomFactor)
dev.ramp(toVideoZoomFactor:clamped,withRate:25.0)
dev.unlockForConfiguration()
}catch{}
}
return
}
guard !isReconfiguringSession else {return}
isReconfiguringSession=true
currentDevice=dev
updateDeviceInfo(dev)
zoomFactor=zoom
updateZoomLabel()
let cur=currentInput
sessionQueue.async{[weak self] in
guard let self else {return}
self.session.beginConfiguration()
if let cur=cur{self.session.removeInput(cur)}
var newInput:AVCaptureDeviceInput?
if let inDev=try? AVCaptureDeviceInput(device:dev),self.session.canAddInput(inDev){
self.session.addInput(inDev)
newInput=inDev
}
do{
try dev.lockForConfiguration()
dev.videoZoomFactor=min(max(zoom,1.0),dev.activeFormat.videoMaxZoomFactor)
dev.unlockForConfiguration()
}catch{}
self.session.commitConfiguration()
CameraModel.configureConnectionOrientation(self.photoOutput.connection(with:.video))
DispatchQueue.main.async{[weak self] in
if let newInput=newInput{self?.currentInput=newInput}
self?.isReconfiguringSession=false
}
}
}

private func updateZoomLabel(){
if(currentDevice?.deviceType == .builtInUltraWideCamera){
activeZoomLabel=".5"
}else if(currentDevice?.deviceType == .builtInTelephotoCamera){
let tot=Double(zoomFactor)*5.0
if(abs(tot - 5.0) < 0.25){activeZoomLabel="5x"}
else if(abs(tot - 10.0) < 0.35){activeZoomLabel="10x"}
else{activeZoomLabel=String(format:"%.1fx",tot)}
}else{
if(abs(zoomFactor-2.0)<0.2){activeZoomLabel="2x"}
else if(zoomFactor<1.4){activeZoomLabel="1x"}
else{activeZoomLabel=String(format:"%.1fx",zoomFactor)}
}
}

func setManualExposure(iso:Float,duration:Double){
guard let dev=currentDevice else {return}
currentISO=iso
currentDuration=duration
isManualExposure=true
DispatchQueue.global(qos:.userInitiated).async{
do{
try dev.lockForConfiguration()
let t=CMTime(seconds:duration,preferredTimescale:1000000)
dev.setExposureModeCustom(duration:t,iso:iso,completionHandler:nil)
dev.unlockForConfiguration()
}catch{}
}
}

func setAutoExposure(){
guard let dev=currentDevice else {return}
isManualExposure=false
sessionQueue.async{[weak self] in
do{
try dev.lockForConfiguration()
if(dev.isExposureModeSupported(.continuousAutoExposure)){
dev.exposureMode = .continuousAutoExposure
}
dev.unlockForConfiguration()
}catch{}
let newISO=dev.iso
let newDur=dev.exposureDuration.seconds
DispatchQueue.main.async{
self?.currentISO=newISO
self?.currentDuration=newDur
}
}
}

func setWhiteBalance(kelvin:Float){
guard let dev=currentDevice else {return}
currentWB=kelvin
isManualWB=true
DispatchQueue.global(qos:.userInitiated).async{
do{
try dev.lockForConfiguration()
let tt=AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature:kelvin,tint:0)
var g=dev.deviceWhiteBalanceGains(for:tt)
let mx=dev.maxWhiteBalanceGain
g.redGain=max(1.0,min(g.redGain,mx))
g.greenGain=max(1.0,min(g.greenGain,mx))
g.blueGain=max(1.0,min(g.blueGain,mx))
dev.setWhiteBalanceModeLocked(with:g,completionHandler:nil)
dev.unlockForConfiguration()
}catch{}
}
}

func setAutoWhiteBalance(){
guard let dev=currentDevice else {return}
isManualWB=false
sessionQueue.async{[weak self] in
do{
try dev.lockForConfiguration()
if(dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance)){
dev.whiteBalanceMode = .continuousAutoWhiteBalance
}
dev.unlockForConfiguration()
}catch{}
let tt=dev.temperatureAndTintValues(for:dev.deviceWhiteBalanceGains)
let kelvin=tt.temperature
DispatchQueue.main.async{
if(kelvin >= 2500 && kelvin <= 8000){
self?.currentWB=kelvin
}
}
}
}

func pauseCamera(){
sessionQueue.async{[weak self] in
self?.session.stopRunning()
}
}

func resumeCamera(){
sessionQueue.async{[weak self] in
self?.session.startRunning()
}
}

func switchMode(toVideo:Bool){
guard toVideo != isVideoMode else {return}
isVideoMode=toVideo
let mic=AVCaptureDevice.default(for:.audio)
let curAudio=audioInput
sessionQueue.async{[weak self] in
guard let self else {return}
self.session.beginConfiguration()
if(toVideo){
self.session.removeOutput(self.photoOutput)
self.session.sessionPreset = .high
var newAudio:AVCaptureDeviceInput?
if let mic=mic,let micIn=try? AVCaptureDeviceInput(device:mic),self.session.canAddInput(micIn){
self.session.addInput(micIn)
newAudio=micIn
}
if(self.session.canAddOutput(self.movieOutput)){
self.session.addOutput(self.movieOutput)
}
DispatchQueue.main.async{[weak self] in
if let newAudio=newAudio{self?.audioInput=newAudio}
}
}else{
if let a=curAudio{
self.session.removeInput(a)
}
self.session.removeOutput(self.movieOutput)
self.session.sessionPreset = .photo
if(self.session.canAddOutput(self.photoOutput)){
self.session.addOutput(self.photoOutput)
if(self.photoOutput.isAppleProRAWSupported){
self.photoOutput.isAppleProRAWEnabled=false
}
self.photoOutput.maxPhotoQualityPrioritization = .speed
}
DispatchQueue.main.async{[weak self] in
self?.audioInput=nil
}
}
self.session.commitConfiguration()
CameraModel.configureConnectionOrientation(self.photoOutput.connection(with:.video))
}
}

func capturePhoto(){
guard !isCapturing else {return}
isCapturing=true
shutterHaptic.prepare()
shutterHaptic.impactOccurred()
triggerFlash()
guard let dev=currentDevice else {isCapturing=false;return}
let prevZoom=dev.videoZoomFactor
let needsZoomReset=(prevZoom != 1.0 || dev.isRampingVideoZoom)
var del:CaptureDelegate!
del=CaptureDelegate(onCaptured:{[weak self,weak dev] in
Task{@MainActor in self?.isCapturing=false}
if needsZoomReset,let dev=dev,let q=self?.sessionQueue{
q.async{
do{
try dev.lockForConfiguration()
dev.videoZoomFactor=min(max(prevZoom,1.0),dev.activeFormat.videoMaxZoomFactor)
dev.unlockForConfiguration()
}catch{}
}
}
},onComplete:{[weak self,weak del] thumb,full,url in
Task{@MainActor in
if let thumb=thumb{self?.latestThumb=thumb}
if let full=full{self?.latestFull=full}
if let url=url{self?.latestDNGURL=url}
if let full=full,let u=url ?? self?.latestDNGURL{
let item=CapturedItem(url:u,thumb:thumb ?? UIImage(),full:full)
self?.capturedItems.append(item)
self?.currentGalleryIndex=(self?.capturedItems.count ?? 1) - 1
}
if let d=del{
self?.photoDelegates.removeAll(where:{$0 === d})
}
}
})
photoDelegates.append(del)
sessionQueue.async{[weak self] in
guard let self else {return}
guard let conn=self.photoOutput.connection(with:.video),conn.isActive,conn.isEnabled else {
Task{@MainActor in self.isCapturing=false}
return
}
let rawFormats=self.photoOutput.supportedRawPhotoPixelFormatTypes(for:.dng).isEmpty
? self.photoOutput.availableRawPhotoPixelFormatTypes
: self.photoOutput.supportedRawPhotoPixelFormatTypes(for:.dng)
guard let fmt=rawFormats.first(where:{AVCapturePhotoOutput.isBayerRAWPixelFormat($0)}) ?? rawFormats.first else {
Task{@MainActor in self.isCapturing=false}
return
}
let s=AVCapturePhotoSettings(rawPixelFormatType:fmt)
s.isAutoStillImageStabilizationEnabled=false
s.photoQualityPrioritization = .speed
if let thumbCodec=s.availableRawEmbeddedThumbnailPhotoCodecTypes.first{
s.rawEmbeddedThumbnailPhotoFormat=[
AVVideoCodecKey:thumbCodec,
AVVideoWidthKey:1024,
AVVideoHeightKey:768
]
}
if(needsZoomReset){
do{
try dev.lockForConfiguration()
if dev.isRampingVideoZoom{dev.cancelVideoZoomRamp()}
dev.videoZoomFactor=1.0
dev.unlockForConfiguration()
}catch{}
Thread.sleep(forTimeInterval:0.08)
}
self.photoOutput.capturePhoto(with:s,delegate:del)
}
}

func toggleRecording(){
if(movieOutput.isRecording){
movieOutput.stopRecording()
isRecording=false
}else{
let url=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("\(UUID().uuidString).mov")
let del=MovieDelegate{[weak self] in
Task{@MainActor in
self?.isRecording=false
}
}
self.movieDelegate=del
movieOutput.startRecording(to:url,recordingDelegate:del)
isRecording=true
}
}

func triggerFlash(){
captured=true
DispatchQueue.main.asyncAfter(deadline:.now()+0.18){self.captured=false}
}
}

final class CaptureDelegate:NSObject,AVCapturePhotoCaptureDelegate,@unchecked Sendable{
private let onCaptured:(@Sendable ()->Void)?
private let onComplete:@Sendable (UIImage?,UIImage?,URL?)->Void
private var capturedHandled=false
init(onCaptured:(@Sendable ()->Void)?=nil,onComplete:@escaping @Sendable (UIImage?,UIImage?,URL?)->Void){
self.onCaptured=onCaptured
self.onComplete=onComplete
super.init()
}
private func notifyCapturedOnce(){
if(!capturedHandled){
capturedHandled=true
onCaptured?()
}
}
func photoOutput(_ o:AVCapturePhotoOutput,didFinishProcessingPhoto p:AVCapturePhoto,error:Error?){
notifyCapturedOnce()
guard error==nil,let d=p.fileDataRepresentation() else {return}
let tmp=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("RawCam_\(UUID().uuidString).dng")
try? d.write(to:tmp)
let thumb=CaptureDelegate.makeImage(d,maxSize:180)
let full=CaptureDelegate.makeImage(d,maxSize:3200)
PHPhotoLibrary.shared().performChanges({
let req=PHAssetCreationRequest.forAsset()
req.addResource(with:.photo,data:d,options:nil)
}){succ,_ in
if(succ){
self.onComplete(thumb,full,tmp)
}
}
}
func photoOutput(_ o:AVCapturePhotoOutput,didFinishCaptureFor s:AVCaptureResolvedPhotoSettings,error:Error?){
notifyCapturedOnce()
}
static func makeImage(_ d:Data,maxSize:Int)->UIImage?{
guard let src=CGImageSourceCreateWithData(d as CFData,nil) else {return UIImage(data:d)}
let opts:[CFString:Any]=[
kCGImageSourceCreateThumbnailFromImageAlways:true,
kCGImageSourceThumbnailMaxPixelSize:maxSize,
kCGImageSourceCreateThumbnailWithTransform:true
]
guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) else {return UIImage(data:d)}
return UIImage(cgImage:cg)
}
}

final class MovieDelegate:NSObject,AVCaptureFileOutputRecordingDelegate,@unchecked Sendable{
private let onComplete:@Sendable ()->Void
init(onComplete:@escaping @Sendable ()->Void){
self.onComplete=onComplete
super.init()
}
func fileOutput(_ o:AVCaptureFileOutput,didFinishRecordingTo u:URL,from c:[AVCaptureConnection],error:Error?){
guard error==nil else {try? FileManager.default.removeItem(at:u);return}
PHPhotoLibrary.shared().performChanges({
PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:u)
}){_,_ in
try? FileManager.default.removeItem(at:u)
self.onComplete()
}
}
}

class PreviewUIView:UIView{
override class var layerClass:AnyClass{AVCaptureVideoPreviewLayer.self}
var previewLayer:AVCaptureVideoPreviewLayer{layer as! AVCaptureVideoPreviewLayer}
var onPinch:((CGFloat)->Void)?
var onTap:((CGPoint,CGPoint)->Void)?

override init(frame:CGRect){
super.init(frame:frame)
setupGestures()
}
required init?(coder:NSCoder){
super.init(coder:coder)
setupGestures()
}
override func layoutSubviews(){
super.layoutSubviews()
if let conn=previewLayer.connection{
if #available(iOS 17.0, *){
if conn.isVideoRotationAngleSupported(90){conn.videoRotationAngle=90}
}else if conn.isVideoOrientationSupported{
conn.videoOrientation = .portrait
}
}
}
private func setupGestures(){
let p=UIPinchGestureRecognizer(target:self,action:#selector(handlePinch(_:)))
p.cancelsTouchesInView=false
addGestureRecognizer(p)
let t=UITapGestureRecognizer(target:self,action:#selector(handleTap(_:)))
t.cancelsTouchesInView=false
addGestureRecognizer(t)
}
func performLensTransition(zoomIn:Bool){
guard bounds.width>0,bounds.height>0 else {return}
let blur=UIBlurEffect(style:.dark)
let fog=UIVisualEffectView(effect:nil)
fog.frame=bounds
fog.autoresizingMask=[.flexibleWidth,.flexibleHeight]
addSubview(fog)
UIView.animate(withDuration:0.20,delay:0,options:[.curveEaseIn],animations:{
fog.effect=blur
},completion:{_ in
UIView.animate(withDuration:0.32,delay:0.22,options:[.curveEaseOut],animations:{
fog.effect=nil
fog.alpha=0.0
},completion:{_ in
fog.removeFromSuperview()
})
})
}
@objc private func handlePinch(_ g:UIPinchGestureRecognizer){
if(g.state == .changed){
onPinch?(g.scale)
g.scale=1.0
}
}
@objc private func handleTap(_ g:UITapGestureRecognizer){
if let conn=previewLayer.connection{
if #available(iOS 17.0, *){
if conn.isVideoRotationAngleSupported(90){conn.videoRotationAngle=90}
}else if conn.isVideoOrientationSupported{
conn.videoOrientation = .portrait
}
}
let loc=g.location(in:self)
let devPoint=previewLayer.captureDevicePointConverted(fromLayerPoint:loc)
onTap?(loc,devPoint)
}
}

struct CameraPreview:UIViewRepresentable{
let session:AVCaptureSession
let cam:CameraModel
let onPinch:(CGFloat)->Void
let onTap:(CGPoint,CGPoint)->Void
func makeUIView(context:Context)->PreviewUIView{
let v=PreviewUIView()
v.backgroundColor = .black
v.previewLayer.session=session
v.previewLayer.videoGravity = .resizeAspectFill
if let conn=v.previewLayer.connection{
if #available(iOS 17.0, *){
if conn.isVideoRotationAngleSupported(90){conn.videoRotationAngle=90}
}else if conn.isVideoOrientationSupported{
conn.videoOrientation = .portrait
}
}
v.onPinch=onPinch
v.onTap=onTap
cam.onLensTransition={[weak v] zoomIn in
v?.performLensTransition(zoomIn:zoomIn)
}
return v
}
func updateUIView(_ uiView:PreviewUIView,context:Context){
cam.onLensTransition={[weak uiView] zoomIn in
uiView?.performLensTransition(zoomIn:zoomIn)
}
uiView.onPinch=onPinch
uiView.onTap=onTap
if let conn=uiView.previewLayer.connection{
if #available(iOS 17.0, *){
if conn.isVideoRotationAngleSupported(90){conn.videoRotationAngle=90}
}else if conn.isVideoOrientationSupported{
conn.videoOrientation = .portrait
}
}
}
}

struct FocusReticleView:View{
var body:some View{
ZStack{
RoundedRectangle(cornerRadius:4)
.stroke(Color.yellow,lineWidth:1.5)
.frame(width:60,height:60)
Rectangle().fill(Color.yellow).frame(width:8,height:1.5).offset(y:-30)
Rectangle().fill(Color.yellow).frame(width:8,height:1.5).offset(y:30)
Rectangle().fill(Color.yellow).frame(width:1.5,height:8).offset(x:-30)
Rectangle().fill(Color.yellow).frame(width:1.5,height:8).offset(x:30)
}
}
}

func computePreviewRect(for ratio:String,container:CGSize)->CGRect{
let w=container.width
let h=container.height
if(w<=0 || h<=0){return .zero}
let isLandscape=w>h
let targetW:CGFloat
let targetH:CGFloat
switch ratio{
case "1:1":
let s=min(w,h)
targetW=s
targetH=s
case "16:9":
if(isLandscape){
targetH=min(h,w*9.0/16.0)
targetW=targetH*16.0/9.0
}else{
targetW=min(w,h*9.0/16.0)
targetH=targetW*16.0/9.0
}
default:
if(isLandscape){
targetH=min(h,w*3.0/4.0)
targetW=targetH*4.0/3.0
}else{
targetW=min(w,h*3.0/4.0)
targetH=targetW*4.0/3.0
}
}
let x=(w-targetW)/2.0
let y=(h-targetH)/2.0
return CGRect(x:x,y:y,width:targetW,height:targetH)
}

struct GridOverlay:View{
var body:some View{
GeometryReader{g in
Path{p in
let w=g.size.width
let h=g.size.height
p.move(to:CGPoint(x:w/3,y:0));p.addLine(to:CGPoint(x:w/3,y:h))
p.move(to:CGPoint(x:2*w/3,y:0));p.addLine(to:CGPoint(x:2*w/3,y:h))
p.move(to:CGPoint(x:0,y:h/3));p.addLine(to:CGPoint(x:w,y:h/3))
p.move(to:CGPoint(x:0,y:2*h/3));p.addLine(to:CGPoint(x:w,y:2*h/3))
}
.stroke(Color.white.opacity(0.18),lineWidth:0.5)
}
}
}

struct LevelOverlayView:View{
@ObservedObject var level:LevelModel
var body:some View{
HStack(spacing:8){
Rectangle().fill(level.isLevel ? Color.yellow : Color.white.opacity(0.75)).frame(width:34,height:1.5)
Circle().fill(level.isLevel ? Color.yellow : Color.white.opacity(0.75)).frame(width:3.5,height:3.5)
Rectangle().fill(level.isLevel ? Color.yellow : Color.white.opacity(0.75)).frame(width:34,height:1.5)
}
.rotationEffect(.degrees(level.angle))
.opacity(level.opacity)
.animation(.easeInOut(duration:0.12),value:level.opacity)
}
}

struct ZoomableImageView:View{
let image:UIImage
@State private var scale:CGFloat=1.0
@State private var lastScale:CGFloat=1.0
@State private var offset:CGSize = .zero
@State private var lastOffset:CGSize = .zero

var body:some View{
GeometryReader{g in
let w=g.size.width
let h=g.size.height
let imgW=image.size.width
let imgH=image.size.height
let aspect=imgW/max(imgH,1)
let containerAspect=w/max(h,1)
let fitW:CGFloat = aspect > containerAspect ? w : min(w,h*aspect)
let fitH:CGFloat = aspect > containerAspect ? min(h,w/aspect) : h
let maxOffsetX = max(0,(fitW*scale-w)/2)
let maxOffsetY = max(0,(fitH*scale-h)/2)

Image(uiImage:image)
.resizable()
.scaledToFit()
.scaleEffect(scale)
.offset(offset)
.gesture(
SimultaneousGesture(
MagnificationGesture()
.onChanged{v in
let delta=v/lastScale
lastScale=v
scale=min(max(scale*delta,1.0),6.0)
}
.onEnded{_ in
lastScale=1.0
if(scale <= 1.05){
withAnimation(.spring(response:0.3,dampingFraction:0.8)){
scale=1.0
offset = .zero
lastOffset = .zero
}
}
},
DragGesture(minimumDistance:scale>1.05 ? 10 : 100000)
.onChanged{v in
guard scale>1.05 else {return}
let rawX=lastOffset.width+v.translation.width
let rawY=lastOffset.height+v.translation.height
offset=CGSize(
width:min(max(rawX,-maxOffsetX),maxOffsetX),
height:min(max(rawY,-maxOffsetY),maxOffsetY)
)
}
.onEnded{_ in
lastOffset=offset
if(scale <= 1.05){
withAnimation(.spring(response:0.3,dampingFraction:0.8)){
scale=1.0
offset = .zero
lastOffset = .zero
}
}
}
)
)
.onTapGesture(count:2){
withAnimation(.spring(response:0.3,dampingFraction:0.8)){
if(scale>1.05){
scale=1.0
offset = .zero
lastOffset = .zero
}else{
scale=2.5
offset = .zero
lastOffset = .zero
}
}
}
.frame(width:w,height:h)
}
}
}


struct ShareActivityView:UIViewControllerRepresentable{
let items:[Any]
func makeUIViewController(context:Context)->UIActivityViewController{
UIActivityViewController(activityItems:items,applicationActivities:nil)
}
func updateUIViewController(_ ui:UIActivityViewController,context:Context){}
}

struct ContentView:View{
@StateObject private var cam=CameraModel()
@StateObject private var level=LevelModel()
@State private var showShare=false
@State private var showProControls=false

var body:some View{
GeometryReader{g in
let geom=computePreviewRect(for:cam.aspectRatio,container:g.size)
ZStack{
Color.black.ignoresSafeArea()
ZStack{
CameraPreview(session:cam.session,cam:cam,onPinch:{scale in
cam.setZoomPinch(scale:scale)
},onTap:{viewPt,devPt in
cam.focusAndExpose(viewPoint:viewPt,devicePoint:devPt)
})
if(cam.showGrid){
GridOverlay()
}
if(cam.showFocusReticle),let pt=cam.focusPoint{
FocusReticleView()
.position(pt)
.transition(.scale(scale:1.3).combined(with:.opacity))
}
}
.frame(width:geom.width,height:geom.height)
.position(x:geom.midX,y:geom.midY)
.clipped()
if(cam.showLevel){
LevelOverlayView(level:level)
.position(x:geom.midX,y:geom.midY)
}
if(cam.captured){
Color.white.opacity(0.85).ignoresSafeArea()
}
VStack(spacing:0){
topBar(safeTop:g.safeAreaInsets.top)
Spacer()
if(showProControls){
proPanel
.transition(.move(edge:.bottom).combined(with:.opacity))
}
zoomSelector
bottomBar(safeBottom:g.safeAreaInsets.bottom)
}
}
}
.onAppear{level.start()}
.onDisappear{level.stop()}
.fullScreenCover(isPresented:$cam.showGallery,onDismiss:{cam.resumeCamera()}){
galleryView
}
}

private func topBar(safeTop:CGFloat)->some View{
HStack(spacing:8){
Button(action:{cam.showGrid.toggle()}){
Image(systemName:cam.showGrid ? "grid" : "grid.slash")
.font(.system(size:13,weight:.medium))
.foregroundColor(cam.showGrid ? .yellow : .white.opacity(0.8))
.frame(width:32,height:32)
.background(Color.black.opacity(0.45))
.clipShape(Circle())
}
Button(action:{cam.showLevel.toggle()}){
Image(systemName:cam.showLevel ? "level.fill" : "level")
.font(.system(size:13,weight:.medium))
.foregroundColor(cam.showLevel ? .yellow : .white.opacity(0.8))
.frame(width:32,height:32)
.background(Color.black.opacity(0.45))
.clipShape(Circle())
}
HStack(spacing:4){
ratioBtn("4:3")
ratioBtn("1:1")
ratioBtn("16:9")
}
.padding(.horizontal,6)
.padding(.vertical,4)
.background(Color.black.opacity(0.45))
.clipShape(Capsule())
Spacer()
HStack(spacing:5){
Text(cam.activeLensName)
.font(.system(size:10,weight:.bold,design:.monospaced))
.foregroundColor(.yellow)
Text("·")
.font(.system(size:10,weight:.bold))
.foregroundColor(.white.opacity(0.35))
Text("ƒ/\(String(format:"%.1f",cam.currentAperture))")
.font(.system(size:10,weight:.bold,design:.monospaced))
.foregroundColor(.white.opacity(0.9))
}
.padding(.horizontal,9)
.padding(.vertical,6)
.background(Color.black.opacity(0.5))
.clipShape(Capsule())
Button(action:{withAnimation(.spring(response:0.35,dampingFraction:0.8)){showProControls.toggle()}}){
HStack(spacing:3){
Text("PRO")
.font(.system(size:11,weight:.bold,design:.monospaced))
Image(systemName:showProControls ? "chevron.down" : "slider.vertical.3")
.font(.system(size:10))
}
.foregroundColor(showProControls ? .yellow : .white.opacity(0.8))
.padding(.horizontal,10)
.padding(.vertical,6)
.background(Color.black.opacity(0.45))
.clipShape(Capsule())
}
}
.padding(.horizontal,16)
.padding(.top,max(safeTop,16)+10)
}

private func ratioBtn(_ r:String)->some View{
Button(action:{
withAnimation(.spring(response:0.35,dampingFraction:0.8)){
cam.aspectRatio=r
}
}){
Text(r)
.font(.system(size:10,weight:.bold,design:.monospaced))
.foregroundColor(cam.aspectRatio==r ? .yellow : .white.opacity(0.6))
.padding(.horizontal,4)
}
}

private var proPanel:some View{
VStack(spacing:8){
HStack{
Text("ƒ/\(String(format:"%.1f",cam.currentAperture))")
.font(.system(size:11,weight:.bold,design:.monospaced))
.foregroundColor(.white.opacity(0.8))
.padding(.horizontal,8)
.padding(.vertical,3)
.background(Color.white.opacity(0.12))
.clipShape(Capsule())
Spacer()
Button(action:{cam.setAutoExposure();cam.setAutoWhiteBalance()}){
Text("AUTO ALL")
.font(.system(size:10,weight:.bold,design:.monospaced))
.foregroundColor((!cam.isManualExposure && !cam.isManualWB) ? .yellow : .white.opacity(0.7))
.padding(.horizontal,10)
.padding(.vertical,3)
.background(Color.white.opacity(0.12))
.clipShape(Capsule())
}
}
HStack{
Text("ISO \(Int(cam.currentISO))")
.font(.system(size:11,weight:.bold,design:.monospaced))
.foregroundColor(.yellow)
.frame(width:64,alignment:.leading)
Slider(value:Binding(
get:{cam.currentISO},
set:{cam.setManualExposure(iso:$0,duration:cam.currentDuration)}
),in:cam.minISO...cam.maxISO)
}
HStack{
Text("S \(formatSec(cam.currentDuration))")
.font(.system(size:11,weight:.bold,design:.monospaced))
.foregroundColor(.yellow)
.frame(width:64,alignment:.leading)
Slider(value:Binding(
get:{cam.currentDuration},
set:{cam.setManualExposure(iso:cam.currentISO,duration:$0)}
),in:cam.minDuration...cam.maxDuration)
}
HStack{
Text("WB \(Int(cam.currentWB))K")
.font(.system(size:11,weight:.bold,design:.monospaced))
.foregroundColor(.yellow)
.frame(width:64,alignment:.leading)
Slider(value:Binding(
get:{cam.currentWB},
set:{cam.setWhiteBalance(kelvin:$0)}
),in:2500...8000)
}
}
.padding(12)
.background(Color.black.opacity(0.7))
.cornerRadius(12)
.padding(.horizontal,16)
.padding(.bottom,8)
}

private var zoomSelector:some View{
HStack(spacing:14){
if(cam.hasUltraWide){zoomPill(".5")}
zoomPill("1x")
zoomPill("2x")
if(cam.hasTelephoto){zoomPill("5x")}
}
.padding(.vertical,4)
.padding(.horizontal,12)
.background(Color.black.opacity(0.5))
.clipShape(Capsule())
.padding(.bottom,12)
}

private func zoomPill(_ lbl:String)->some View{
let active=isPillActive(lbl)
let showExact=(active && !isExactPreset(lbl))
let displayText=showExact ? cam.currentDisplayZoomText : (lbl=="5x" && abs(cam.currentTotalZoom - 10.0) < 0.2 ? "10x" : lbl)
return Button(action:{
UISelectionFeedbackGenerator().selectionChanged()
withAnimation(.spring(response:0.22,dampingFraction:0.85)){
if(active && !isExactPreset(lbl)){
cam.snapToNearestIntegerZoom()
}else if(lbl=="5x" && active){
if(abs(cam.currentTotalZoom - 5.0) < 0.25){
cam.setPresetZoom("10x")
}else{
cam.setPresetZoom("5x")
}
}else{
cam.setPresetZoom(lbl)
}
}
}){
Text(displayText)
.font(.system(size:displayText.count>3 ? 10 : 12,weight:.bold,design:.monospaced))
.foregroundColor(active ? .yellow : .white)
.frame(minWidth:30,minHeight:30)
.padding(.horizontal,displayText.count>3 ? 6 : 0)
.background(active ? Color.white.opacity(0.2) : Color.clear)
.clipShape(Capsule())
}
}

private func isPillActive(_ lbl:String)->Bool{
if(lbl==".5" && cam.currentDevice?.deviceType == .builtInUltraWideCamera){return true}
if(lbl=="5x" && (cam.currentDevice?.deviceType == .builtInTelephotoCamera || cam.currentTotalZoom >= 4.5)){return true}
if(cam.currentDevice?.deviceType == .builtInWideAngleCamera){
if(lbl=="1x" && cam.zoomFactor < 1.5){return true}
if(lbl=="2x" && cam.zoomFactor >= 1.5 && cam.zoomFactor < 4.5){return true}
}
return cam.activeZoomLabel == lbl
}

private func isExactPreset(_ lbl:String)->Bool{
let z=cam.currentTotalZoom
switch lbl{
case ".5":return abs(z - 0.5) < 0.08
case "1x":return abs(z - 1.0) < 0.08
case "2x":return abs(z - 2.0) < 0.08
case "5x":return abs(z - 5.0) < 0.08 || abs(z - 10.0) < 0.08
default:return false
}
}

private func bottomBar(safeBottom:CGFloat)->some View{
HStack{
Button(action:{
if(cam.latestFull != nil || !cam.capturedItems.isEmpty){
cam.currentGalleryIndex=max(0,cam.capturedItems.count-1)
cam.pauseCamera()
cam.showGallery=true
}
}){
ZStack{
RoundedRectangle(cornerRadius:8)
.stroke(Color.white.opacity(0.7),lineWidth:1.5)
.frame(width:46,height:46)
if let img=cam.latestThumb{
Image(uiImage:img)
.resizable()
.scaledToFill()
.frame(width:42,height:42)
.clipShape(RoundedRectangle(cornerRadius:6))
}else{
Image(systemName:"photo")
.foregroundColor(.white.opacity(0.7))
}
}
}
Spacer()
Button(action:{
if(cam.isVideoMode){cam.toggleRecording()}
else{cam.capturePhoto()}
}){
ZStack{
Circle().stroke(Color.white,lineWidth:3.5).frame(width:74,height:74)
if(cam.isVideoMode){
if(cam.isRecording){
RoundedRectangle(cornerRadius:6).fill(Color.red).frame(width:28,height:28)
}else{
Circle().fill(Color.red).frame(width:60,height:60)
}
}else{
Circle().fill(cam.isCapturing ? Color.white.opacity(0.4) : Color.white).frame(width:62,height:62)
.scaleEffect(cam.isCapturing ? 0.92 : 1.0)
.animation(.spring(response:0.18,dampingFraction:0.6),value:cam.isCapturing)
}
}
}
.disabled(!cam.isReady || cam.isCapturing)
Spacer()
Button(action:{
withAnimation(.spring(response:0.35,dampingFraction:0.8)){cam.switchMode(toVideo:!cam.isVideoMode)}
}){
Text(cam.isVideoMode ? "PHOTO" : "VIDEO")
.font(.system(size:11,weight:.bold,design:.monospaced))
.foregroundColor(.white.opacity(0.8))
.frame(width:46,height:46)
.background(Color.white.opacity(0.15))
.clipShape(Circle())
}
}
.padding(.horizontal,24)
.padding(.bottom,max(safeBottom,16)+10)
}

private var galleryView:some View{
ZStack{
Color.black.ignoresSafeArea()
if(!cam.capturedItems.isEmpty){
TabView(selection:$cam.currentGalleryIndex){
ForEach(Array(cam.capturedItems.enumerated()),id:\.element.id){idx,item in
ZoomableImageView(image:item.full)
.tag(idx)
}
}
.tabViewStyle(.page(indexDisplayMode:.never))
}else if let img=cam.latestFull{
ZoomableImageView(image:img)
}
VStack{
HStack(spacing:12){
Button(action:{showShare=true}){
Image(systemName:"square.and.arrow.up")
.font(.system(size:16,weight:.semibold))
.foregroundColor(.white)
.frame(width:38,height:38)
.background(Color.black.opacity(0.6))
.clipShape(Circle())
}
Spacer()
if(!cam.capturedItems.isEmpty){
Text("\(cam.currentGalleryIndex+1) / \(cam.capturedItems.count)")
.font(.system(size:12,weight:.bold,design:.monospaced))
.foregroundColor(.white.opacity(0.8))
.padding(.horizontal,10)
.padding(.vertical,6)
.background(Color.black.opacity(0.5))
.clipShape(Capsule())
}
Button(action:{cam.showGallery=false}){
Image(systemName:"xmark")
.font(.system(size:15,weight:.bold))
.foregroundColor(.white)
.frame(width:38,height:38)
.background(Color.black.opacity(0.6))
.clipShape(Circle())
}
}
.padding(.horizontal,16)
.padding(.top,50)
Spacer()
if let curItem=cam.currentCapturedItem{
HStack{
Text("RAW DNG • \(curItem.url.lastPathComponent)")
.font(.system(size:11,weight:.medium,design:.monospaced))
.foregroundColor(.white.opacity(0.7))
Spacer()
}
.padding(.horizontal,16)
.padding(.bottom,30)
}else if let url=cam.latestDNGURL{
HStack{
Text("RAW DNG • \(url.lastPathComponent)")
.font(.system(size:11,weight:.medium,design:.monospaced))
.foregroundColor(.white.opacity(0.7))
Spacer()
}
.padding(.horizontal,16)
.padding(.bottom,30)
}
}
}
.sheet(isPresented:$showShare){
if let item=cam.currentCapturedItem{
ShareActivityView(items:[item.url])
}else if let url=cam.latestDNGURL{
ShareActivityView(items:[url])
}
}
}

private func formatSec(_ sec:Double)->String{
if(sec >= 1.0){return String(format:"%.1fs",sec)}
let denom=Int(round(1.0/sec))
return "1/\(denom)"
}
}
