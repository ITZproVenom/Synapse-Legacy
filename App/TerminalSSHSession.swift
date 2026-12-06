import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import SynapseCore

/// One manually opened connection. There is intentionally no model adapter,
/// exec/forwarding entry point, credential storage, or automatic reconnect.
final class TerminalSSHSession: @unchecked Sendable {
    enum Update: Sendable {
        case connected
        case output([UInt8])
        case ended(String?)
    }

    private enum Failure: Error { case rejected, closed }
    private static let eventLoops = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private let loop: EventLoop
    private let endpoint: TerminalHostEndpoint
    private let auth: PinnedAuthentication
    private let onUpdate: @Sendable (Update) -> Void
    // The event loop owns mutable connection state.
    private var parent: Channel?
    private var shell: Channel?
    private var deadline: Scheduled<Void>?
    private var started = false
    private var ready = false
    private var ended = false

    init(enrollment: EnrolledTerminalHost, username: String, password: String,
         onUpdate: @escaping @Sendable (Update) -> Void) throws {
        let pin = try enrollment.validatedPin()
        guard (1...128).contains(username.utf8.count), username.utf8.allSatisfy({
            $0 >= 33 && $0 <= 126
        }), (1...2048).contains(password.utf8.count),
              !password.utf8.contains(0) else { throw Failure.rejected }

        loop = Self.eventLoops.next()
        endpoint = pin.endpoint
        auth = PinnedAuthentication(pin: pin, username: username, password: password)
        self.onUpdate = onUpdate
    }

    func start(columns: Int, rows: Int) {
        let size = Self.terminalSize(columns: columns, rows: rows)
        loop.execute {
            guard !self.started, !self.ended else { return }
            self.started = true
            self.deadline = self.loop.scheduleTask(in: .seconds(20)) { [weak self] in
                self?.finish("The SSH connection timed out.")
            }
            let bootstrap = ClientBootstrap(group: self.loop)
                .connectTimeout(.seconds(10))
                .channelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        let handler = NIOSSHHandler(
                            role: .client(.init(userAuthDelegate: self.auth, serverAuthDelegate: self.auth)),
                            allocator: channel.allocator,
                            inboundChildChannelInitializer: nil
                        )
                        let pipeline = channel.pipeline.syncOperations
                        try pipeline.addHandler(handler)
                        try pipeline.addHandler(ParentErrors { [weak self] error in
                            self?.finish(error)
                        })
                    }
                }

            bootstrap.connect(host: self.endpoint.host, port: Int(self.endpoint.port)).whenComplete { result in
                switch result {
                case .success(let parent):
                    guard !self.ended else { parent.close(promise: nil); return }
                    self.parent = parent
                    parent.closeFuture.whenComplete { [weak self] _ in
                        self?.finish(nil)
                    }
                    self.openShell(size: size, on: parent)
                case .failure:
                    self.finish("Could not connect to the enrolled host.")
                }
            }
        }
    }

    func sendTypedBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, bytes.count <= 8192 else { return }
        loop.execute {
            guard self.ready, !self.ended, let shell = self.shell else { return }
            guard shell.isWritable else { self.finish("The SSH host is no longer accepting input."); return }
            var buffer = shell.allocator.buffer(capacity: bytes.count)
            buffer.writeBytes(bytes)
            shell.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(buffer)))
                .whenFailure { [weak self] _ in self?.finish("SSH input could not be sent.") }
        }
    }

    func resize(columns: Int, rows: Int) {
        let size = Self.terminalSize(columns: columns, rows: rows)
        loop.execute {
            guard self.ready, !self.ended, let shell = self.shell else { return }
            shell.triggerUserOutboundEvent(SSHChannelRequestEvent.WindowChangeRequest(
                terminalCharacterWidth: size.columns, terminalRowHeight: size.rows,
                terminalPixelWidth: 0, terminalPixelHeight: 0
            ), promise: nil)
        }
    }

    func close() { loop.execute { self.finish(nil) } }

    private func openShell(size: Size, on parent: Channel) {
        parent.pipeline.handler(type: NIOSSHHandler.self).flatMap { handler -> EventLoopFuture<Channel> in
            guard !self.ended else { return self.loop.makeFailedFuture(Failure.closed) }
            let promise = self.loop.makePromise(of: Channel.self)
            handler.createChannel(promise, channelType: .session) { channel, type in
                guard !self.ended, type == .session else {
                    return channel.eventLoop.makeFailedFuture(Failure.rejected)
                }
                self.shell = channel
                return channel.pipeline.addHandler(Shell(
                    size: size,
                    ready: { [weak self] in
                        guard let self, !self.ended else { return }
                        self.ready = true
                        self.deadline?.cancel()
                        self.deadline = nil
                        self.onUpdate(.connected)
                    },
                    bytes: { [weak self] data in
                        guard let self, !self.ended else { return }
                        self.onUpdate(.output(data))
                    },
                    failed: { [weak self] reason in self?.finish(reason) }
                ))
            }
            return promise.futureResult
        }.whenComplete { [weak self] result in
            switch result {
            case .success(let channel):
                channel.closeFuture.whenComplete { [weak self] _ in self?.finish(nil) }
            case .failure:
                self?.finish("The enrolled host did not open an SSH shell.")
            }
        }
    }

    private func finish(_ message: String?) {
        guard !ended else { return }
        ended = true
        auth.clear()
        ready = false
        deadline?.cancel()
        deadline = nil
        shell?.close(promise: nil)
        parent?.close(promise: nil)
        shell = nil
        parent = nil
        onUpdate(.ended(message))
    }

    private typealias Size = (columns: Int, rows: Int)
    private static func terminalSize(columns: Int, rows: Int) -> Size {
        (min(max(columns, 1), 500), min(max(rows, 1), 200))
    }

    private final class PinnedAuthentication: NIOSSHClientServerAuthenticationDelegate,
                                                NIOSSHClientUserAuthenticationDelegate {
        private let pin: TerminalHostPin
        private let username: String
        private var password: String?
        private var verified = false

        init(pin: TerminalHostPin, username: String, password: String) {
            self.pin = pin
            self.username = username
            self.password = password
        }

        func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
            verified = false
            let fields = String(openSSHPublicKey: hostKey).split(separator: " ")
            do {
                guard fields.count == 2, let blob = Data(base64Encoded: String(fields[1]))
                else { throw TerminalHostPinError.invalidPublicKey }
                try TerminalHostPin.verify(endpoint: pin.endpoint, approvedPin: pin, publicKeyBlob: blob)
                verified = true
                validationCompletePromise.succeed(())
            } catch {
                clear()
                validationCompletePromise.fail(error)
            }
        }

        func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                    nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
            defer { password = nil }
            guard verified, availableMethods.contains(.password), let password else {
                nextChallengePromise.succeed(nil)
                return
            }
            nextChallengePromise.succeed(.init(username: username, serviceName: "",
                offer: .password(.init(password: password))))
        }

        func clear() { verified = false; password = nil }
    }

    private final class ParentErrors: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
        let failed: (String) -> Void
        init(_ failed: @escaping (String) -> Void) { self.failed = failed }

        func errorCaught(context: ChannelHandlerContext, error: Error) {
            if error is TerminalHostPinError {
                failed("The server’s host key did not match the enrolled fingerprint.")
            } else {
                failed("The SSH connection failed. Check the host and login details.")
            }
            context.close(promise: nil)
        }
    }

    private final class Shell: ChannelInboundHandler {
        typealias InboundIn = SSHChannelData
        private enum Phase { case beginning, pty, shell, ready }
        private var phase: Phase = .beginning
        private let size: Size
        private let ready: () -> Void
        private let bytes: ([UInt8]) -> Void
        private let failed: (String) -> Void

        init(size: Size, ready: @escaping () -> Void, bytes: @escaping ([UInt8]) -> Void,
             failed: @escaping (String) -> Void) {
            self.size = size
            self.ready = ready
            self.bytes = bytes
            self.failed = failed
        }

        func channelActive(context: ChannelHandlerContext) {
            phase = .pty
            context.triggerUserOutboundEvent(SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true, term: "xterm-256color", terminalCharacterWidth: size.columns,
                terminalRowHeight: size.rows, terminalPixelWidth: 0, terminalPixelHeight: 0,
                terminalModes: .init([:])
            ), promise: nil)
            context.fireChannelActive()
        }

        func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
            switch event {
            case is ChannelSuccessEvent:
                switch phase {
                case .pty:
                    phase = .shell
                    context.triggerUserOutboundEvent(SSHChannelRequestEvent.ShellRequest(wantReply: true),
                                                     promise: nil)
                case .shell:
                    phase = .ready
                    ready()
                default: break
                }
            case is ChannelFailureEvent:
                failed("The enrolled host declined the interactive terminal.")
                context.close(promise: nil)
            case is SSHChannelRequestEvent.ExitStatus, is SSHChannelRequestEvent.ExitSignal:
                context.close(promise: nil)
            default: context.fireUserInboundEventTriggered(event)
            }
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let message = unwrapInboundIn(data)
            if case .byteBuffer(let buffer) = message.data, buffer.readableBytes <= 262_144 {
                bytes(Array(buffer.readableBytesView))
            }
        }

        func errorCaught(context: ChannelHandlerContext, error: Error) {
            failed("The SSH terminal stopped unexpectedly.")
            context.close(promise: nil)
        }
    }
}
