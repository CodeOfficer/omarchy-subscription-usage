import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "codeofficer.subscription-usage"
  ipcTarget: "codeofficer.subscription-usage"
  manageIpc: false

  property double nowMs: Date.now()
  // The panel has two views, ← → or 1 2 to move: Overview (each plan at a
  // glance) and Debug (which checks on each provider's data pass, fail or changed).
  readonly property var viewNames: ["Overview", "Debug"]
  property int view: 0
  readonly property color foreground: Color.popups.text
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool alarming: shown.some(function(id) { return Model.paceAlarm(providerAt(id), nowMs, paceTolerance) })
  // Providers are looked up by id rather than handed through a Repeater's
  // modelData: QML turns nested arrays there into list types that fail
  // Array.isArray, and the cards would lose their charts and lists.
  // Settings from the manifest schema (Setup › Plugins, or `omarchy bar set`).
  readonly property var shown: service.shown
  readonly property real paceTolerance: service.intSetting("paceTolerancePercent", 5, 0, 25) / 100
  readonly property bool barShowsReset: String(service.setting("barDetail", "Percent")) === "Percent and reset"

  function providerAt(id) {
    return service.record(id)
  }

  implicitWidth: usageButton.implicitWidth
  implicitHeight: usageButton.implicitHeight

  function refresh() {
    nowMs = Date.now()
    service.refresh()
  }

  // Provider ids whose card shows its daily chart instead of its limits.
  // Every card starts on its limits each time the panel opens.
  property var dailyIds: []

  function showDaily(id, on) {
    dailyIds = dailyIds.filter(function(other) { return other !== id }).concat(on ? [id] : [])
  }

  function showView(index) {
    view = (index + viewNames.length) % viewNames.length
    panelFlick.contentY = 0
  }

  function scrollBy(steps) {
    var top = Math.max(0, panelFlick.contentHeight - panelFlick.height)
    panelFlick.contentY = Math.max(0, Math.min(top, panelFlick.contentY + steps * Style.space(60)))
  }

  onOpenedChanged: if (opened) {
    nowMs = Date.now()
    dailyIds = []
    showView(0)
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  Timer {
    interval: 30000
    repeat: true
    running: true
    onTriggered: root.nowMs = Date.now()
  }

  Service {
    id: service
    settings: root.settings
  }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.refresh(); return "ok" }
    function view(index: string): string { root.showView(parseInt(index, 10) - 1); return root.viewNames[root.view] }
    function debug(): string { root.showView(root.view === 1 ? 0 : 1); return root.viewNames[root.view] }
    function daily(id: string): string { var on = root.dailyIds.indexOf(id) < 0; root.showDaily(id, on); return on ? "daily" : "limits" }
    function signin(id: string): string { return service.signIn(id) ? "opened" : "not available" }
    function setup(id: string): string { return service.setUp(id) ? "opened" : "not available" }
    function status(): string {
      var result = { refreshing: service.refreshing, signingIn: service.signingIn, error: service.lastError }
      root.shown.forEach(function(id) { result[id] = root.providerStatus(service.record(id)) })
      return JSON.stringify(result)
    }
  }

  function providerStatus(provider) {
    var headline = provider ? provider.headline : null
    return {
      window: Model.windowName(headline),
      remaining: headline ? headline.remaining : null,
      resetsAt: headline && Model.started(headline) ? new Date(headline.resetMs).toISOString() : "",
      behindPace: Model.paceAlarm(provider, nowMs, root.paceTolerance),
      signInNeeded: !!provider && provider.signInNeeded === true,
      setupNeeded: !!provider && provider.setupNeeded === true,
      tokenSource: provider ? provider.tokenSource || "" : "",
      status: provider ? provider.status : "",
      problems: provider && Array.isArray(provider.warnings) ? provider.warnings : [],
      run: provider && provider.debug ? provider.debug : null
    }
  }

  // The checks the Debug view lists: the collector run, then the record's own.
  function checksOf(provider) {
    var run = provider && provider.debug ? provider.debug : null
    var list = []
    if (run) {
      var seconds = (run.ms / 1000).toFixed(1) + " s"
      list.push({ name: "Collector ran · " + seconds, state: run.exitCode === 0 ? "pass" : "fail",
        detail: run.exitCode === 0 ? "" : "exit " + run.exitCode + (run.stderr ? " · " + run.stderr : "") })
    }
    return list.concat(provider && Array.isArray(provider.checks) ? provider.checks : [])
  }

  WidgetButton {
    id: usageButton
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: vertical ? -1 : barContent.implicitWidth + Style.space(16)
    // The bar shows icons only; the names are here.
    tooltipText: Model.barTooltip(root.shown.map(root.providerAt), root.nowMs)
    active: root.alarming
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton || buttonCode === Qt.MiddleButton) root.refresh()
      else root.toggle()
    }

    // Icon and percent per provider: the icons tell them apart, so the bar
    // stays narrow as providers are added.
    Row {
      id: barContent
      anchors.centerIn: parent
      spacing: Style.space(10)

      Repeater {
        model: root.shown
        delegate: ProviderChip {
          required property string modelData
          provider: root.providerAt(modelData)
          iconSource: service.iconOf(modelData)
          tintIcon: service.tinted(modelData)
          accent: service.accentOf(modelData)
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: usageButton
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(410))
    // Never taller than the screen; scrolls (↑ ↓ or the wheel) when the
    // content is taller than the panel.
    contentHeight: panel.fittedContentHeight(panelContent.implicitHeight, Style.space(960))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.refresh()
      onMoveRequested: function(dx, dy) {
        if (dx !== 0) root.showView(root.view + dx)
        else if (dy !== 0) root.scrollBy(dy)
      }
      onTextKey: function(text) {
        if (text === "r" || text === "R") root.refresh()
        else if (text === "1" || text === "2") root.showView(Number(text) - 1)
        else if (text === "d" || text === "D") root.showView(root.view === 1 ? 0 : 1)
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: panelContent.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: panelContent
          width: panelFlick.width
          spacing: Style.space(12)

          RowLayout {
            width: parent.width

            Text {
              Layout.fillWidth: true
              text: "SUBSCRIPTION USAGE"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Text {
              text: service.refreshing ? "Refreshing…" : "← → · R refresh"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }

          // View tabs: the current one bright, click or 1 2 to switch.
          Row {
            spacing: Style.space(14)

            Repeater {
              model: root.viewNames
              delegate: Text {
                required property string modelData
                required property int index
                text: (index + 1) + " " + modelData.toUpperCase()
                color: index === root.view ? root.foreground : root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: index === root.view
                font.underline: index === root.view

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.showView(index)
                }
              }
            }
          }

          PanelSeparator { width: parent.width; foreground: root.foreground }

          Repeater {
            model: root.shown
            delegate: Column {
              required property string modelData
              required property int index
              width: panelContent.width
              spacing: Style.space(12)

              PanelSeparator { visible: index > 0; width: parent.width; foreground: root.foreground }

              OverviewCard {
                visible: root.view === 0
                width: parent.width
                provider: root.providerAt(modelData)
                iconSource: service.iconOf(modelData)
                tintIcon: service.tinted(modelData)
              }

              ChecksCard {
                visible: root.view === 1
                width: parent.width
                provider: root.providerAt(modelData)
                iconSource: service.iconOf(modelData)
                tintIcon: service.tinted(modelData)
              }
            }
          }

          Text {
            visible: service.lastError !== "" && root.view !== 1
            width: parent.width
            textFormat: Text.PlainText
            text: service.lastError
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }
        }
      }
    }
  }

  component ProviderIcon: Item {
    id: providerIcon
    property url source: ""
    property bool tinted: false
    property color color: root.foreground
    property real iconSize: Style.space(12)
    width: iconSize
    height: iconSize

    Image {
      anchors.fill: parent
      source: providerIcon.source
      visible: !providerIcon.tinted
      sourceSize.width: providerIcon.iconSize * 2
      sourceSize.height: providerIcon.iconSize * 2
      fillMode: Image.PreserveAspectFit
    }

    Image {
      id: maskIcon
      anchors.fill: parent
      source: providerIcon.source
      visible: false
      sourceSize.width: providerIcon.iconSize * 2
      sourceSize.height: providerIcon.iconSize * 2
      fillMode: Image.PreserveAspectFit
    }

    MultiEffect {
      anchors.fill: parent
      source: maskIcon
      visible: providerIcon.tinted
      colorization: 1.0
      colorizationColor: providerIcon.color
    }
  }

  component ProviderChip: Row {
    id: chip
    required property var provider
    property url iconSource: ""
    property bool tintIcon: false
    // The icon's own colour for the percent; the theme's when the icon is tinted.
    property string accent: ""
    readonly property var headline: provider ? provider.headline : null
    readonly property bool behind: Model.paceAlarm(provider, root.nowMs, root.paceTolerance)
    spacing: Style.space(4)
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined

    ProviderIcon {
      anchors.verticalCenter: parent.verticalCenter
      source: chip.iconSource
      tinted: chip.tintIcon
      color: chip.behind ? root.urgent : root.barForeground
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      // Percent only by default, to keep the bar narrow (setting barDetail).
      text: !chip.headline ? "—"
        : Model.percent(chip.headline.used) + (root.barShowsReset ? " · " + Model.shortResetText(chip.headline, root.nowMs) : "")
      color: chip.behind ? root.urgent : (chip.accent !== "" ? chip.accent : root.barForeground)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  // Icon, name, and one line under it: shared by both views.
  component CardHeader: Row {
    id: header
    property var provider
    property url iconSource: ""
    property bool tintIcon: false
    property string line: ""
    property color lineColor: root.dim
    property color nameColor: root.foreground
    spacing: Style.space(9)

    ProviderIcon {
      anchors.verticalCenter: parent.verticalCenter
      source: header.iconSource
      tinted: header.tintIcon
      color: header.nameColor
      iconSize: Style.space(18)
    }

    Column {
      width: parent.width - x
      spacing: Style.space(2)

      Text {
        textFormat: Text.PlainText
        text: header.provider ? header.provider.name : ""
        color: header.nameColor
        font.family: root.fontFamily
        font.pixelSize: Style.font.title
        font.bold: true
      }

      Text {
        visible: header.line !== ""
        width: parent.width
        textFormat: Text.PlainText
        text: header.line
        color: header.lineColor
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }
    }
  }

  component SectionTitle: Text {
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
  }

  // ---- 1 Overview: the plan at a glance -------------------------------

  // One limit as a progress bar: its name, share used and reset above it.
  component WindowBar: Column {
    id: windowBar
    property var limit: null
    property string title: Model.windowTitle(limit)
    property string detail: ""
    property color fill: root.foreground
    property bool behind: false
    readonly property color shade: behind ? root.urgent : fill
    spacing: Style.space(4)

    RowLayout {
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: windowBar.title
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Text {
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: Model.resetText(windowBar.limit, root.nowMs)
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Text {
        text: windowBar.limit ? Model.percent(windowBar.limit.used) : ""
        color: windowBar.shade
        font.family: root.fontFamily
        font.pixelSize: Style.font.title
        font.bold: true
      }
    }

    Rectangle {
      width: parent.width
      height: Style.space(12)
      radius: Style.space(3)
      color: Qt.alpha(root.foreground, 0.15)

      Rectangle {
        width: parent.width * (windowBar.limit ? windowBar.limit.used : 0)
        height: parent.height
        radius: parent.radius
        color: windowBar.shade
      }

      // How much of the window has gone, on the same scale as use: fill
      // short of the mark is use behind time. The reset countdown says the
      // same in words, so there is no line for it.
      Rectangle {
        visible: !!windowBar.limit && windowBar.limit.windowMs > 0 && Model.started(windowBar.limit)
        x: Math.round(parent.width * Model.timeGone(windowBar.limit, root.nowMs)) - width / 2
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(2)
        height: parent.height + Style.space(6)
        radius: width / 2
        color: root.foreground
        opacity: 0.85
      }
    }

    Text {
      visible: text !== ""
      width: parent.width
      textFormat: Text.PlainText
      text: windowBar.detail
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  component OverviewCard: Column {
    id: card
    required property var provider
    property url iconSource: ""
    property bool tintIcon: false
    readonly property var pace: provider ? provider.pace : null
    readonly property var windows: Model.planWindows(provider)
    // The bars take the brand's colour; the theme's when it has none.
    readonly property string brand: provider ? service.fillOf(provider.id) : ""
    readonly property color fill: brand !== "" ? brand : root.foreground
    readonly property bool hasDays: !!provider && Array.isArray(provider.recentDays) && provider.recentDays.length > 0
    readonly property bool daily: hasDays && root.dailyIds.indexOf(provider.id) >= 0
    readonly property var others: Model.otherLimits(provider)
    readonly property var headline: provider ? provider.headline : null
    readonly property bool behind: Model.paceAlarm(provider, root.nowMs, root.paceTolerance)
    spacing: Style.space(8)

    Item {
      width: parent.width
      height: cardHeader.implicitHeight

      CardHeader {
        id: cardHeader
        width: parent.width
        provider: card.provider
        iconSource: card.iconSource
        tintIcon: card.tintIcon
        nameColor: card.behind ? root.urgent : root.foreground
        // The windows below say the rest; a line only when there are none.
        line: card.headline ? "" : (card.provider.status || "Usage limit unavailable")
      }

      // Limits or the daily chart, for this provider alone. Without daily
      // counts (Suno) there is nothing to switch to.
      Row {
        visible: card.hasDays
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(12)

        Repeater {
          model: ["Limits", "Daily"]
          delegate: Text {
            required property string modelData
            required property int index
            readonly property bool current: card.daily === (index === 1)
            text: modelData
            color: current ? root.foreground : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: current
            font.underline: current

            MouseArea {
              anchors.fill: parent
              anchors.margins: -Style.space(5)
              cursorShape: Qt.PointingHandCursor
              onClicked: root.showDaily(card.provider.id, index === 1)
            }
          }
        }
      }
    }

    // One bar per time window of the plan. Repeated by index: objects lose
    // identity through modelData.
    Repeater {
      model: card.daily ? 0 : card.windows.length
      delegate: WindowBar {
        required property int index
        width: card.width
        limit: card.windows[index] || null
        detail: limit ? limit.detail : ""
        fill: card.fill
        // Red follows the paced window (the week or month), as on the bar.
        behind: card.behind && !!limit && !!card.pace && limit.rawLabel === card.pace.rawLabel
      }
    }

    // A notice from the provider while numbers still show: old numbers
    // (a lapsed sign-in) in the alarm colour, anything else dim.
    Text {
      visible: !!card.headline && !!card.provider.status
      width: parent.width
      textFormat: Text.PlainText
      text: card.provider.status || ""
      color: card.provider.live === false ? root.urgent : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      wrapMode: Text.WordWrap
      maximumLineCount: 3
      elide: Text.ElideRight
    }

    // A one-time step that keeps this provider live (Gemini: sign omp in).
    Text {
      visible: card.provider && card.provider.live === false && card.provider.setupNeeded === true && service.canSetUp(card.provider.id)
      textFormat: Text.PlainText
      text: "→ " + (service.config(card.provider.id) && service.config(card.provider.id).setup ? service.config(card.provider.id).setup.label : "")
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
      font.underline: true

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: service.setUp(card.provider.id)
      }
    }

    // No CLI keeps this provider's sign-in: open the plugin's own browser
    // window for it (bin/browser-signin).
    Text {
      visible: card.provider && card.provider.signInNeeded === true && service.canSignIn(card.provider.id)
      textFormat: Text.PlainText
      text: service.signingIn ? "Signing in… close the window when done" : "→ Sign in to " + card.provider.name
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
      font.underline: !service.signingIn

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: service.signIn(card.provider.id)
      }
    }

    Column {
      visible: card.daily
      width: parent.width
      spacing: Style.space(5)

      SectionTitle {
        text: "LAST 7 DAYS · " + Model.tokenCount(Model.recentTotal(card.provider.recentDays)) + " TOKENS"
      }

      Row {
        id: dailyChart
        width: parent.width
        spacing: Style.space(4)

        Repeater {
          model: card.provider.recentDays

          delegate: Column {
            required property var modelData
            readonly property real tokens: Model.dayTokens(modelData)
            readonly property real peak: Math.max(1, Model.recentPeak(card.provider.recentDays))
            width: (dailyChart.width - dailyChart.spacing * 6) / 7
            spacing: Style.space(2)

            Text {
              width: parent.width
              text: Model.tokenCount(parent.tokens)
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignHCenter
            }

            Item {
              width: parent.width
              height: Style.space(36)

              Rectangle {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(Style.space(8), parent.width - Style.space(8))
                height: parent.parent.tokens > 0 ? Math.max(1, parent.height * parent.parent.tokens / parent.parent.peak) : 0
                radius: Style.space(2)
                color: card.fill
              }
            }

            Text {
              width: parent.width
              text: Model.dayLabel(parent.modelData.date)
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              horizontalAlignment: Text.AlignHCenter
            }
          }
        }
      }
    }

    // Limits that aren't the plan's own time windows (Suno's visual credits
    // and downloads; Claude and GPT models on Gemini's plan).
    Repeater {
      model: card.daily ? 0 : card.others.length
      delegate: WindowBar {
        required property int index
        width: card.width
        limit: card.others[index] || null
        title: limit ? limit.label : ""
        fill: card.fill
      }
    }
  }

  // ---- 2 Debug: checks on each provider's data -------------------------

  component ChecksCard: Column {
    id: checksCard
    required property var provider
    property url iconSource: ""
    property bool tintIcon: false
    readonly property var checks: root.checksOf(provider)
    readonly property int failed: checks.filter(function(c) { return c.state === "fail" }).length
    readonly property int changed: checks.filter(function(c) { return c.state === "changed" }).length
    readonly property int skippedCount: checks.filter(function(c) { return c.state === "skipped" }).length
    readonly property int passed: checks.length - failed - changed - skippedCount
    spacing: Style.space(6)

    CardHeader {
      width: parent.width
      provider: checksCard.provider
      iconSource: checksCard.iconSource
      tintIcon: checksCard.tintIcon
      lineColor: checksCard.failed > 0 ? root.urgent : root.dim
      line: checksCard.checks.length === 0 ? "Not checked yet"
        : checksCard.failed > 0 ? checksCard.failed + " failed · " + checksCard.passed + " passed" + (checksCard.skippedCount ? " · " + checksCard.skippedCount + " skipped" : "")
        : checksCard.changed > 0 ? "All good · " + checksCard.changed + " changed since baseline"
        : "All " + checksCard.checks.length + " checks pass"
    }

    Repeater {
      model: checksCard.checks
      delegate: Column {
        required property var modelData
        width: checksCard.width
        spacing: Style.space(1)

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: (modelData.state === "pass" ? "✓  " : modelData.state === "changed" ? "◆  " : modelData.state === "skipped" ? "–  " : "✗  ") + modelData.name
          color: modelData.state === "fail" ? root.urgent : modelData.state === "changed" ? root.foreground : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: modelData.state === "fail" || modelData.state === "changed"
          opacity: modelData.state === "skipped" ? 0.6 : 1
        }

        Text {
          visible: modelData.detail !== "" && modelData.state !== "skipped"
          width: parent.width
          leftPadding: Style.space(18)
          textFormat: Text.PlainText
          text: modelData.detail
          color: modelData.state === "fail" ? root.urgent : root.dim
          opacity: modelData.state === "skipped" ? 0.6 : 1
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }
    }
  }
}
