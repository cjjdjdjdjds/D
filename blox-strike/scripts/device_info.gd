class_name DeviceInfo
extends RefCounted
## Detects whether the game runs on a phone / tablet (touch) or a desktop.
##
## Native Android/iOS builds report the platform directly. In the Web build
## we ask the browser: a mobile User-Agent, or a coarse primary pointer with
## several touch points (covers iPadOS, which reports itself as a Mac).
## Any device with a touchscreen is also treated as mobile.


static func is_mobile() -> bool:
	if OS.has_feature("android") or OS.has_feature("ios"):
		return true
	if DisplayServer.is_touchscreen_available():
		return true
	if OS.has_feature("web"):
		var result: Variant = JavaScriptBridge.eval(
			"(() => {"
			+ " const ua = navigator.userAgent || '';"
			+ " const mobileUA = /Android|iPhone|iPad|iPod|Mobile|Silk|IEMobile/i.test(ua);"
			+ " const coarse = window.matchMedia && matchMedia('(pointer: coarse)').matches;"
			+ " return mobileUA || (coarse && (navigator.maxTouchPoints || 0) > 1);"
			+ "})()"
		)
		return result == true
	return false
