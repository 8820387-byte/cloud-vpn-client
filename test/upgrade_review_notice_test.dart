import 'package:fl_clash/xboard/features/update_check/services/upgrade_review.dart';
import 'package:fl_clash/xboard/features/update_check/models/update_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('old or damaged review data no longer blocks a new session', () async {
    SharedPreferences.setMockInitialValues({
      'cloud_pending_manual_s5_v1':true,
      'cloud_reviewed_client_build_v1':'older',
      PendingUpgradeSnapshot.storageKey:'broken',
      'unrelated':'preserve'
    });
    final handoff=InstallHandoff();
    expect(handoff.blocked,isFalse);
    await handoff.clearLegacyReview();
    final prefs=await SharedPreferences.getInstance();
    expect(prefs.getKeys(),{'unrelated'});
    handoff.handingOff=true;
    expect(handoff.blocked,isTrue);
    handoff.handingOff=false;
    expect(handoff.blocked,isFalse);
  });
}
