import SwiftUI
import CueKeyCore

struct VoiceRelaySheetView: View {
    let mode: VoiceRelayMode
    @EnvironmentObject private var appState: AppStateStore
    @StateObject private var recorder = VoiceRelayManager()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text(mode == .direct ? "🎙 语音直出接力" : "✨ 第一人称语音润色接力")
                        .font(.title3.bold())
                    Text(mode == .direct
                         ? "说话后自动本地 20ms VAD 静音过滤并去口癖，完成后左上角返回原 App 自动上屏。"
                         : "说出你的真实想法或代拟指令，润色为目标语并附母语回译，返回键盘直接点选。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)

                statusView

                Spacer()

                controlButtons
            }
            .padding(20)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        recorder.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                recorder.startRecording()
            }
            .onDisappear {
                recorder.cancel()
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch recorder.stage {
        case .idle:
            Text("准备就绪，点下方按钮开始录音")
                .foregroundStyle(.secondary)
        case .recording(let elapsed, let level, let dbfs):
            VStack(spacing: 12) {
                Text(VoiceActivityDetector.formatLevelBars(level))
                    .font(.system(size: 36, design: .monospaced))
                    .foregroundStyle(.red)
                Text(String(format: "正在听 · %.1fs · %d dB", elapsed, dbfs))
                    .font(.headline.monospacedDigit())
                Text("引擎：\(appState.config.voiceEngineType == .systemOnDevice ? "Apple 端侧离线" : appState.config.asrModel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        case .processing(let msg):
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text(msg)
                    .font(.subheadline)
            }
            .padding(24)
        case .completed(let transcript, let candidates):
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Label("已写入共享缓存，点击左上角返回原 App 即可自动上屏！", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.green)

                    GroupBox("转写结果") {
                        Text(transcript)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    if !candidates.isEmpty {
                        GroupBox("润色候选（回到键盘点击即可上屏目标语）") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(candidates.enumerated()), id: \.offset) { _, cand in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cand.text)
                                            .font(.body.weight(.medium))
                                        if !cand.backTranslation.isEmpty {
                                            Text("参考：\(cand.backTranslation)")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                }
            }
        case .failed(let err):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    @ViewBuilder
    private var controlButtons: some View {
        switch recorder.stage {
        case .recording:
            Button {
                recorder.stopAndProcess(mode: mode, appState: appState)
            } label: {
                Label("说完了，开始转写", systemImage: "stop.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        case .processing:
            EmptyView()
        default:
            HStack(spacing: 12) {
                Button {
                    recorder.startRecording()
                } label: {
                    Label("重新录音", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)

                Button("完成关闭") {
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
