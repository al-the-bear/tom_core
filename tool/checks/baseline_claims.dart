// The D4rt rule `tom-core.baseline-claims` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): a completion `*_changes.md`
// document's `## What changed` section says what a `Tom*` symbol did at the
// baseline only about symbols the baseline had.
//
// Every other rule checks a document against the code as it is. Part 3 of a
// changes document describes the baseline, commit `3bdb9f0`, and compares only
// against it (completion/README.md § 4, the AS-IS rule), so a claim there is
// about a tree nothing else reads. One shape of it is decidable: a clause
// whose subject is a backticked `Tom*` symbol and whose verb is past tense --
// `` `TomFoo` returned a growable list`` -- asserts the symbol was there to do
// it. A symbol the baseline does not mention at all means the sentence
// describes an intermediate state of the code (which the contract forbids) or
// nothing. The symbol is the leading identifier of the span (`` `TomFoo.all()`
// `` is about `TomFoo`); one adverb may stand before the verb (`previously`,
// `once`, ...). Four look-alikes are not claims, each by a rule:
//
// - the symbol is the object of what precedes it (a preposition or relative
//   word directly before it: ``looking for `TomFoo` opened the file``);
// - the verb is a passive participle (``a `TomFoo` shared by two isolates``);
// - the clause is negative (`` `TomFoo` did not exist ``, which is how a
//   missing symbol should be described);
// - the verb stands alone as a pro-form (``not that the `TomFoo` did;``).
//
// One finding, `absent-symbol`, per claim about a symbol the baseline lacks,
// at its document and line.
//
// The baseline index is every `Tom*` identifier in a Dart file of tom_core at
// `3bdb9f0` -- declaration, reference or comment alike, so only a symbol that
// did not exist at all is reported. A rule script runs no process and reads no
// git history, and the commit never changes, so the index is written below
// once, from
//
//   git grep -ohP '\bTom[A-Z][A-Za-z0-9_]*' 3bdb9f0 -- '*.dart' | sort -u
//
// in tom_ai/core (864 identifiers). An index of fewer than 200 names, or no
// `*_changes.md` document, is not measured (a finding), never clean. The
// documents lie outside the scope (the `completion` parameter), so the rule
// is declared `deterministic: false`. A finding names its document as
// `<completion>/<name>.md`.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.baseline-claims';
const baseline = '3bdb9f0';
const sectionHeading = '## What changed';

/// A backticked span opening with a `Tom*` identifier, then a past-tense
/// verb: group 1 the symbol, 2 the verb, 3 the dozen characters after it.
final claim = RegExp(
  r"`(Tom[A-Z][A-Za-z0-9_]*)[^`\n]*`(?:'s)?\s+"
  r'(?:(?:previously|once|originally|then|also|still|only|never|always|'
  r'already)\s+)?'
  r'(used to|was|were|had|did|[a-z]+ed)\b'
  r'([^\n]{0,12})',
);

/// A word directly before the span that makes the symbol its object.
final governed = RegExp(
  r'\b(?:for|of|to|with|by|from|about|on|in|into|at|than|that|which|whom)'
  r'\s+(?:the\s+|a\s+|an\s+)?$',
  caseSensitive: false,
);

/// What follows a verb that turns the clause into something other than a
/// claim: a passive `by`, a negation, or punctuation (a pro-form).
final notAClaimAfter = RegExp(
  r'^(?:\s+by\b|\s+not\b|\s+no\b|\s+never\b|[^\s\w])',
);

void check(CheckContext c) {
  final completion = c.parameters['completion'];
  if (completion is! String || completion.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no `completion` parameter names the completion corpus: nothing measured',
    );
    return;
  }
  final known = <String>{
    for (final w in baselineIndex.split(RegExp(r'\s+')))
      if (w.isNotEmpty) w,
  };
  // The baseline held hundreds of Tom* names; a handful means a broken index.
  if (known.length < 200) {
    c.finding(
      '$code.not-measured',
      'only ${known.length} Tom* identifiers in the $baseline index: '
          'nothing measured',
    );
    return;
  }
  final names = changesDocuments(c, completion);
  if (names.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no *_changes.md under $completion: nothing measured',
    );
    return;
  }
  for (final name in names) {
    final path = '$completion/$name';
    final text = c.text(path) ?? '';
    for (final section in whatChanged(text)) {
      final firstLine = section['line'] as int;
      final body = section['body'] as String;
      for (final m in claim.allMatches(body)) {
        final from = m.start < 40 ? 0 : m.start - 40;
        if (governed.hasMatch(body.substring(from, m.start))) continue;
        if (notAClaimAfter.hasMatch(m.group(3)!)) continue;
        final symbol = m.group(1)!;
        if (known.contains(symbol)) continue;
        final snippet = m.group(0)!.split('\n').first;
        c.finding(
          '$code.absent-symbol',
          '`$symbol` did not exist at $baseline, so this cannot describe the '
              'baseline: $snippet',
          file: path,
          line: firstLine + '\n'.allMatches(body.substring(0, m.start)).length,
          evidence: symbol,
        );
      }
    }
  }
}

/// `{line, body}` of each `## What changed` section of [text]: the 1-based
/// line of its heading and the text from the heading to the next `## `.
List<Map<String, Object>> whatChanged(String text) {
  final sections = <Map<String, Object>>[];
  final lines = text.split('\n');
  int? start;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!line.startsWith('## ')) continue;
    if (start != null) {
      sections.add({
        'line': start + 1,
        'body': lines.sublist(start, i).join('\n'),
      });
      start = null;
    }
    if (line.trim() == sectionHeading) start = i;
  }
  if (start != null) {
    sections.add({'line': start + 1, 'body': lines.sublist(start).join('\n')});
  }
  return sections;
}

/// The `*_changes.md` documents directly in the corpus folder, sorted.
List<String> changesDocuments(CheckContext c, String completion) {
  final dir = Directory('${c.folder}/$completion');
  if (!dir.existsSync()) return [];
  final names = <String>[];
  for (final e in dir.listSync()) {
    if (e is! File) continue;
    final name = e.path.substring(e.path.lastIndexOf('/') + 1);
    if (name.endsWith('_changes.md')) names.add(name);
  }
  names.sort();
  return names;
}

/// Every `Tom*` identifier in a Dart file of tom_core at the baseline commit
/// (see the header for the command that wrote it).
const baselineIndex = r'''
TomAboutDialog TomAboutListTile TomAbsorbPointer TomAccessControl
TomAccessControlDefinition TomAccessControlHandler TomAccessControlInformation
TomAclBuilder TomAction TomActionChip TomActionContext TomActionController
TomActionTransaction TomActionTrigger TomActionUndo TomAlertDialog TomAlign
TomAnimatedAlign TomAnimatedBase TomAnimatedBuilder TomAnimatedContainer
TomAnimatedCrossFade TomAnimatedDefaultTextStyle
TomAnimatedFractionallySizedBox TomAnimatedIcon TomAnimatedList
TomAnimatedOpacity TomAnimatedPadding TomAnimatedPhysicalModel
TomAnimatedPositioned TomAnimatedPositionedDirectional TomAnimatedRotation
TomAnimatedScale TomAnimatedSize TomAnimatedSlide TomAnimatedSwitcher
TomAnnotationAnalyzer TomAnnotationAnalyzerException
TomAnnotationAnalyzerSyntaxException TomApi TomApiEndpoint
TomApiEndpointImplementation TomApiImplementation TomAppBar TomArgs
TomAspectRatio TomAssetImage TomAuthGuard TomAuthState TomAuthTreeNode
TomAuthTreeView TomAuthenticatedAccess TomAuthenticationAdaptor
TomAuthenticationData TomAuthenticationInfo TomAuthenticationMessage
TomAuthenticationResult TomAuthenticationServer TomAuthenticationService
TomAuthorizable TomAuthorization TomAuthorizationAdapter TomAuthorizationCache
TomAuthorizationCacheEntry TomAuthorizationCacheException
TomAuthorizationCacheExecutor TomAuthorizationCacheRetrieveMessage
TomAuthorizationCacheStoreMessage TomAuthorizationGroup TomAuthorizationGroups
TomAuthorizer TomAuthorizerStrategy TomAutocomplete TomBackButton
TomBackdropFilter TomBadge TomBanner TomBase TomBaseException
TomBaseServerConfiguration TomBaseline TomBasics TomBasicsBridge TomBean
TomBeanLocatorException TomBearerAuthentication TomBinaryOperator TomBool
TomBoolConfig TomBoolProperty TomBottomAppBar TomBottomNavigationBar
TomBottomSheet TomBreadcrumb TomBreakpoint TomBuildBridge TomBuilderBase
TomButton TomButtonBar TomButtonBase TomButtonVariants TomCache TomCacheEntry
TomCacheException TomCacheManager TomCacheRemoveMessage
TomCacheRetrieveMessage TomCacheStoreMessage TomCalendarDatePicker TomCard
TomCarouselView TomCenter TomCheckbox TomCheckboxDecorationMixin
TomCheckboxListTile TomCheckboxMenuButton TomCheckboxStyle
TomCheckedPopupMenuItem TomChip TomChipBase TomChipsDecorationMixin
TomChipsStyle TomChoiceChip TomCircleAvatar TomCircularProgressIndicator
TomClass TomClassExample TomClassIntegrationExample TomClassScanResult
TomClasses TomClient2FAAdaptor TomClientException TomClientJwtToken
TomClientLimitsInformation TomClientRemoteContext
TomClientRemoteContextException TomClientUIException TomClipOval TomClipPath
TomClipRRect TomClipRSuperellipse TomClipRect TomClosable TomCloseAdaptor
TomCloseButton TomColorFiltered TomColorTokens TomColoredBox TomColumn
TomColumnInformation TomCommand TomComponent TomComponentReference
TomCompositeAction TomCompositeStep TomConfig TomConfigProvider
TomConfigResourceProvider TomConsoleLogOutput TomConstrainedBox
TomConstraintsTransformBox TomContainer TomContainerBase TomContentDisposition
TomContext TomContextEntry TomContextProviders TomCore TomCoreKernelBridge
TomCoreServerBridge TomCount TomCountResult TomCreatorCommand
TomCreatorLogOutput TomCtr TomCupertinoActionSheet
TomCupertinoActionSheetAction TomCupertinoActivityIndicator
TomCupertinoAlertDialog TomCupertinoButton TomCupertinoCheckbox
TomCupertinoContextMenu TomCupertinoContextMenuAction TomCupertinoDatePicker
TomCupertinoDialogAction TomCupertinoExpansionTile TomCupertinoForm
TomCupertinoFormBoolSwitch TomCupertinoFormBoolToggle
TomCupertinoFormCurrencyDoubleInput TomCupertinoFormDatePicker
TomCupertinoFormDateRangePicker TomCupertinoFormDateTimePicker
TomCupertinoFormDoubleInput TomCupertinoFormDurationPicker
TomCupertinoFormEnumPicker TomCupertinoFormEnumSegmented
TomCupertinoFormFileUpload TomCupertinoFormIntInput TomCupertinoFormIntPicker
TomCupertinoFormLookupSheet TomCupertinoFormNDateInput
TomCupertinoFormNDoubleInput TomCupertinoFormNIntInput
TomCupertinoFormNStringInput TomCupertinoFormObjectPicker TomCupertinoFormRow
TomCupertinoFormSearchInput TomCupertinoFormSection
TomCupertinoFormStringInput TomCupertinoFormStringListCheckedPicker
TomCupertinoFormStringPicker TomCupertinoFormStringSearchInput
TomCupertinoFormStringSegmented TomCupertinoFormStyle
TomCupertinoFormTimePicker TomCupertinoLinearActivityIndicator
TomCupertinoListSection TomCupertinoListTile TomCupertinoNavigationBar
TomCupertinoNavigationBarBackButton TomCupertinoPageScaffold
TomCupertinoPicker TomCupertinoRadio TomCupertinoScrollbar
TomCupertinoSearchTextField TomCupertinoSegmentedControl TomCupertinoSlider
TomCupertinoSlidingSegmentedControl TomCupertinoSliverNavigationBar
TomCupertinoSliverRefreshControl TomCupertinoSwitch TomCupertinoTabBar
TomCupertinoTabScaffold TomCupertinoTabView TomCupertinoTextField
TomCupertinoTextFormFieldRow TomCupertinoTimerPicker TomCustomAccess
TomCustomMultiChildLayout TomCustomPaint TomCustomScrollView
TomCustomSingleChildLayout TomD4rtDcliBridge TomDartType TomDartscriptBridges
TomDataCell TomDataColumn TomDataRow TomDataSource TomDataSourceInfo
TomDataTable TomDatasourceDriver TomDatasourceInfo TomDatasourceInitException
TomDatePickerDecorationMixin TomDatePickerDialog TomDatePickerStyle
TomDateRange TomDateRangePickerDialog TomDateTime TomDateTimeFormat
TomDateTimeRange TomDbBool TomDbColumn TomDbDate TomDbDateTime TomDbDouble
TomDbInt TomDbMigrationAdaptor TomDbMigrationException TomDbMigrations
TomDbMigrator TomDbString TomDbTable TomDbTime TomDbType TomDbVersion
TomDecoratedBox TomDecoratedSliver TomDefaultErrorHandler
TomDefaultHttpClientFactory TomDefaultTextStyle TomDelete TomDialog
TomDialogBase TomDialogs TomDismissible TomDisposable TomDistLedgerBridge
TomDivider TomDocScannerBridge TomDocSpecsBridge TomDouble TomDoubleConfig
TomDoubleProperty TomDragTarget TomDraggable TomDraggableScrollableSheet
TomDrawer TomDrawerHeader TomDropdownButton TomDropdownButtonFormField
TomDropdownDecorationMixin TomDropdownMenu TomDropdownMenuEntry
TomDropdownMenuFormField TomDropdownMenuItem TomDropdownStyle TomDualAction
TomDummyAuthenticationService TomEditableText TomEffectBase TomElevatedButton
TomEmailField TomEmailFormField TomEmptyState TomEndpoint TomEndpointAccess
TomEndpointBase TomEndpointException TomEndpointHandler
TomEndpointHandlerException TomEndpointPipelineException TomEndpointRouting
TomEndpointRoutingInfo TomEntitlement TomEntitlementAccess TomEntityId TomEnv
TomEnvFile TomEnvironment TomEnvironmentException TomErrorBoundary
TomErrorBoundaryFallbackBuilder TomErrorHandler TomErrorView TomException
TomExceptionExample TomExceptionPropertiesExample TomExecutionContext
TomExecutor TomExpandIcon TomExpandableListForm
TomExpandableListFormController TomExpanded TomExpansionPanel
TomExpansionPanelList TomExpansionPolicy TomExpansionTile TomFadeInImage
TomFadeTransition TomFallbackPlatformUtils TomFamilyBase TomField
TomFieldDecorationMixin TomFieldOld TomFieldPartialStyle TomFieldStyle
TomFieldWidgetAdapter TomFileImage TomFilePickerDecorationMixin
TomFilePickerStyle TomFilledButton TomFilterChip TomFittedBox TomFlexible
TomFlexibleSpaceBar TomFloatingActionButton TomFlow TomFlutterPlatformUtils
TomFlutterPlatformUtis TomFlutterUiTestApp TomFoo TomForm TomFormBoolCheckbox
TomFormBoolField TomFormBoolSwitch TomFormBoolToggle TomFormChildContainer
TomFormClassic TomFormCurrencyDoubleInput TomFormDateCalendar TomFormDateField
TomFormDatePicker TomFormDateRangeField TomFormDateRangePicker
TomFormDateTextInput TomFormDateTimeField TomFormDateTimePicker
TomFormDateTimeRangeField TomFormDateTimeTextInput TomFormDoubleField
TomFormDoubleInput TomFormDoubleInputClassic TomFormDoubleRangeField
TomFormDoubleRangeSlider TomFormDoubleSlider TomFormDurationField
TomFormDurationInput TomFormEmailStringInputClassic TomFormEnumDropdown
TomFormEnumField TomFormEnumFilterChips TomFormEnumListField
TomFormEnumRadioGroup TomFormEnumSegmented TomFormEnumX TomFormErrorBanner
TomFormEvent TomFormEventListener TomFormEventSource TomFormFileDropzone
TomFormFileField TomFormFileUpload TomFormInspector TomFormIntField
TomFormIntFilterChips TomFormIntInput TomFormIntInputClassic
TomFormIntListField TomFormIntRangeField TomFormIntRangeSlider
TomFormIntSlider TomFormIntStepper TomFormLookupDialog TomFormLookupField
TomFormNDateInput TomFormNDoubleInput TomFormNEnumDropdown TomFormNIntInput
TomFormNStringInput TomFormObjectDropdown TomFormObjectField
TomFormObjectFilterChips TomFormObjectListField TomFormObjectX TomFormOld
TomFormPasswordStringInputClassic TomFormPercentDoubleInput TomFormSearchField
TomFormSearchInput TomFormString TomFormStringChoiceChips
TomFormStringDropdown TomFormStringField TomFormStringFilterChips
TomFormStringInput TomFormStringInputClassic TomFormStringListField
TomFormStringMultiCheckbox TomFormStringRadioGroup TomFormStringSearchInput
TomFormStringSegmented TomFormStyle TomFormStyleScope TomFormStyleScopes
TomFormTimeField TomFormTimePicker TomFormTimeRangeField TomFormTimeTextInput
TomForms TomFractionalTranslation TomFractionallySizedBox TomFs
TomFunctionObserver TomFutureBuilder TomGeneratedQuery
TomGenericFieldDecorationMixin TomGestureDetector TomGetSettingsMessage
TomGetSettingsResult TomGlob TomGridTile TomGridTileBar TomGridView TomGroup
TomGroupAccess TomGuestAccess TomHeader TomHealthServer TomHealthService
TomHero TomHttpClientAbstractFactory TomHttpClientFactory TomHttpMethod
TomIcon TomIconButton TomId TomIgnorePointer TomImage TomImageBase
TomImageFiltered TomImageIcon TomIndexedStack TomInfiniteScroll
TomInfiniteScrollState TomInk TomInkImage TomInkResponse TomInkWell
TomInlineListForm TomInputBase TomInputChip TomInputDatePickerFormField TomInt
TomIntConfig TomIntProperty TomInterIsolateLogMessage TomInteractionBase
TomInteractiveViewer TomIntrinsicHeight TomIntrinsicWidth TomIsolateLogOutput
TomIsolateLogging TomJoinTable TomJwtConfiguration TomJwtTokenException
TomLabelBase TomLayoutBuilder TomLicensePage TomLimitedBox
TomLinearProgressIndicator TomList TomListBase TomListBody TomListExample
TomListForm TomListFormToolbar TomListForms TomListLifecycleListener
TomListLifecycleListeners TomListRowMoveButtons TomListTile TomListView
TomListWheelScrollView TomListenableBuilder TomLists TomLiteralSelect
TomLoadingOverlay TomLogLevel TomLogOutput TomLoggable TomLoggableExample
TomLogger TomLoggingContext TomLoggingExecutor TomLoggingWorkerContext
TomLongPressDraggable TomMap TomMapExample TomMaps TomMaster
TomMasterDetailListForm TomMasterDetailListForms TomMasterDetailScaffold
TomMaterial TomMaterialBanner TomMaterialButton TomMd2latexBridge
TomMd2pdfBridge TomMenuAcceleratorLabel TomMenuAnchor TomMenuBar
TomMenuItemButton TomMethodMetadata TomMimeType TomMimeTypeException
TomModalBottomSheet TomMouseRegion TomMultiObservableBuilder
TomMultilineInputDecorationMixin TomMultilineInputStyle TomNBool TomNDateTime
TomNDouble TomNInt TomNOTimezoned TomNOZonedDate TomNOZonedDateTime
TomNOZonedTime TomNString TomNavigationBar TomNavigationBase
TomNavigationDestination TomNavigationDrawer TomNavigationDrawerDestination
TomNavigationRail TomNestedScrollView TomNetworkImage TomNoAccess
TomNoInterface TomNodeBase TomNodeScope TomNullInterface TomOTimezoned
TomOZonedDate TomOZonedDateTime TomOZonedTime TomObject TomObjectBasicsExample
TomObjects TomObservable TomObservableException TomObservables TomObserver
TomObservingWidget TomObservingWidgetState TomOffstage TomOpacity TomOperator
TomOrientationBuilder TomOutlinedButton TomOverflowBar TomOverflowBox
TomPadding TomPageView TomPaginatedDataTable TomPasswordField
TomPasswordFormField TomPasswordHasher TomPersistenceEventHandler
TomPhysicalModel TomPhysicalShape TomPinnedHeaderSliver TomPlatform
TomPlatformUtils TomPolicyNodeBase TomPopupMenuButton TomPopupMenuDivider
TomPopupMenuItem TomPositioned TomPositionedDirectional TomPreparedStatement
TomPrincipal TomPrincipalExample TomProcessMonitorBridge TomProgressBase
TomProject TomProperty TomPth TomPublicAccess TomQuery TomQueryBuilder
TomQuerySentenceCompiler TomQuerySyntaxException TomRadio TomRadioGroup
TomRadioGroupDecorationMixin TomRadioGroupItem TomRadioGroupStyle
TomRadioListTile TomRadioMenuButton TomRangeSlider TomRawChip TomReadonlyStyle
TomRedoAction TomReference TomReflectionBridge TomReflectionInfo TomReflector
TomReflectorException TomRefreshIndicator TomRefreshProgressIndicator
TomRemoteApis TomRemoteLogMessage TomRemoteLogOutput TomRemoteLogResult
TomRemoteLogServer TomReorderHandle TomReorderableList TomReorderableListView
TomRepository TomRepositoryType TomRequestAbortedException TomRequestId
TomRequestLogInfo TomResourceKeyAccess TomResourceKeyProtection TomRichText
TomRole TomRoleAccess TomRotatedBox TomRotationTransition TomRow
TomRowErrorStrip TomRowMoveButtonsPosition TomRuntime TomSafeArea TomScaffold
TomScaleTransition TomScope TomScopeBase TomScopeMixin
TomScreenElementsProvider TomScreenElementsProviderBase TomScrollbar
TomSearchAnchor TomSearchBar TomSegmentedButton TomSegmentedDecorationMixin
TomSegmentedStyle TomSelect TomSelectBase TomSelectableRegion
TomSelectableSource TomSelectableText TomSelectionArea TomSensitiveContent
TomServer TomServerCall TomServerCallError TomServerCallLoad
TomServerCallSpecs TomServerChannel TomServerConfigResourceProvider
TomServerConnectionException TomServerEndpoint TomServerException
TomServerJwtToken TomService TomShaderMask TomShell TomShellException
TomShutdownCleanup TomSignalErrorHandler TomSignalHandler
TomSignalOnDoneHandler TomSimpleAction TomSimpleDialog TomSimpleDialogOption
TomSingleChildScrollView TomSizedBox TomSizedOverflowBox TomSkeletonLoader
TomSlider TomSliderBase TomSliderDecorationMixin TomSliderStyle
TomSliverAppBar TomSliverBase TomSliverConstrainedCrossAxis
TomSliverCrossAxisExpanded TomSliverCrossAxisGroup TomSliverFillRemaining
TomSliverFillViewport TomSliverFixedExtentList TomSliverFloatingHeader
TomSliverGrid TomSliverList TomSliverMainAxisGroup TomSliverOffstage
TomSliverOpacity TomSliverPadding TomSliverPersistentHeader
TomSliverPrototypeExtentList TomSliverReorderableList TomSliverResizingHeader
TomSliverSafeArea TomSliverToBoxAdapter TomSliverVariedExtentList
TomSliverVisibility TomSnackBar TomSnackBarAction TomSpacer
TomSqlDatasourceRepository TomSqlDialect TomStack TomStandalonePlatformUtils
TomStandardSqlDialect TomState TomStatefulBuilder TomStatefulWidget
TomStatelessWidget TomStepper TomStreamBuilder TomString TomStringConfig
TomStringInputDecorationMixin TomStringInputStyle TomStringProperty
TomStyleResolvers TomSubmenuButton TomSwitch TomSwitchDecorationMixin
TomSwitchListTile TomSwitchStyle TomTab TomTabBar TomTabBarView
TomTabPageSelector TomTable TomTableBase TomTableCell TomText TomTextButton
TomTextField TomTextFormField TomTextFormFieldBase TomTextResourceProvider
TomTheme TomThemeScope TomThemeSpec TomTimePickerDecorationMixin
TomTimePickerDialog TomTimePickerStyle TomTimeRange TomTimezone
TomTimezoneException TomTimezoned TomToggleBase TomToggleButtons TomTooltip
TomTransaction TomTransactionException TomTransactionManager
TomTransactionParticipant TomTransactional TomTransform TomTreeBase
TomTreeNode TomTreeSliver TomTreeView TomTweenAnimationBuilder
TomTypePersistenceInfo TomTypedPersistenceBase TomTypes TomUIAuthorization
TomUIAuthorizationAdapter TomUIColorAdapter TomUIColors TomUIGroup
TomUIIconAdapter TomUIIcons TomUIStateController TomUnaryOperator
TomUnconstrainedBox TomUndoAction TomUndoHistory TomUndoRedoContext
TomUnsavedChangesGuard TomUser TomUserAccountsDrawerHeader
TomValueListenableBuilder TomVersionInfo TomVerticalDivider TomVisibility
TomWidget TomWidgetFamily TomWidgetMixin TomWorker TomWorkerContext
TomWorkerException TomWorkerPool TomWorkspace TomWrap TomWs TomYaml
TomYearPicker TomZoneValues TomZoned TomZonedDate TomZonedDateTime
TomZonedTime
''';
