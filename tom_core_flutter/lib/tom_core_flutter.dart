/// Core library for the TOM framework (Flutter Extentions).
///
/// Includes all of tom_core and adds Flutter specific functionality.
library;

export 'package:tom_core_kernel/tom_core_kernel.dart';
export 'package:tom_core_storage/settings.dart'
    show TomSecretStore, TomSecretStoreAvailability, TomSecretStoreException;

export 'src/tomclient/configuration/client_configuration.dart';
export 'src/tomclient/configuration/client_configuration_store.dart';
export 'src/tomclient/configuration/effective_settings.dart';
export 'src/tomclient/configuration/environment_reader.dart';
export 'src/tomclient/configuration/file_configuration_store.dart';
export 'src/tomclient/little_things/client_exceptions.dart';
export 'src/tomclient/preferences/device_preference_json.dart';
export 'src/tomclient/preferences/device_preference_store.dart';
export 'src/tomclient/preferences/device_preferences.dart';
export 'src/tomclient/preferences/encrypted_device_preference_store.dart';
export 'src/tomclient/preferences/platform_device_preference_store.dart';
export 'src/tomclient/preferences/stored_device_preferences.dart';
export 'src/tomclient/preferences/user_preferences_client.dart';
export 'src/tomclient/resources/tom_asset_resource_source.dart';
export 'src/tomclient/resources/tom_properties.dart';
export 'src/tomclient/runtime/bad_certificate_policy.dart';
export 'src/tomclient/runtime/platform_detection_client.dart';
export 'src/tomclient/security/code_scanner.dart';
export 'src/tomclient/security/http_item_sharing_client.dart';
export 'src/tomclient/security/item_share_dialog.dart';
export 'src/tomclient/security/item_sharing_client.dart';
export 'src/tomclient/security/qr_code_view.dart';
export 'src/tomclient/security/secure_token_store.dart';
export 'src/tomclient/security/two_factor_client.dart';
export 'src/tomclient/security/two_factor_flow.dart';
export 'src/tomclient/security/two_factor_texts.dart';
export 'src/tomclient/security/two_factor_totp_client.dart';
export 'src/tomclient/security/two_factor_webauthn_client.dart';
export 'src/tomclient/security/webauthn_platform.dart';

export 'package:tom_reflection/tom_reflection.dart';
export 'package:tom_reflection/generated.dart';
