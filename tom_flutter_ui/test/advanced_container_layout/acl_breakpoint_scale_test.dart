import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// One breakpoint scale: the form styling's TomBreakpoint ladder and the
// advanced container layout's form factors move together.

void main() {
  tearDown(TomBreakpoint.reset);

  test('BPS-01: the defaults are 600 / 1024 on both ladders', () {
    expect(TomBreakpoint.mobile, 600);
    expect(TomBreakpoint.tablet, 1024);
    expect(AclDeviceContext.resolveFormFactor(599), AclFormFactor.phone);
    expect(AclDeviceContext.resolveFormFactor(600), AclFormFactor.tablet);
    expect(AclDeviceContext.resolveFormFactor(1023), AclFormFactor.tablet);
    expect(AclDeviceContext.resolveFormFactor(1024), AclFormFactor.desktop);
  });

  test('BPS-02: one configure call moves both ladders', () {
    TomBreakpoint.configure(mobile: 480, tablet: 800, desktop: 1300);
    expect(TomBreakpoint.resolve('mobile'), 480);
    expect(TomBreakpoint.resolve('tablet'), 800);
    expect(AclDeviceContext.resolveFormFactor(479), AclFormFactor.phone);
    expect(AclDeviceContext.resolveFormFactor(480), AclFormFactor.tablet);
    expect(AclDeviceContext.resolveFormFactor(799), AclFormFactor.tablet);
    expect(AclDeviceContext.resolveFormFactor(800), AclFormFactor.desktop);

    TomBreakpoint.reset();
    expect(AclDeviceContext.resolveFormFactor(800), AclFormFactor.tablet);
  });
}
