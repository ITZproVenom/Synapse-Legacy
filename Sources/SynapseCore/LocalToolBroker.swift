import Foundation

/// A per-run, in-process broker for a small, typed set of read-only tools.
/// The caller, not a model response, must choose the allowlist before the run.
/// This type does not advertise tools to or accept requests from any provider.
public actor LocalToolBroker {
    public enum Tool: String, Hashable, Sendable {
        case integerCalculator = "integer_calculator"
    }

    public enum Rejection: String, Error, LocalizedError, Sendable {
        case unavailable
        case attemptLimitReached
        case invalidArguments
        case divisionByZero

        public var errorDescription: String? {
            switch self {
            case .unavailable: return "This tool is not available for this run."
            case .attemptLimitReached: return "This run has reached its local tool limit."
            case .invalidArguments: return "The local tool arguments are invalid."
            case .divisionByZero: return "The calculator cannot divide by zero."
            }
        }
    }

    private let allowedTools: Set<Tool>
    private var remainingAttempts: Int

    /// Even denied or invalid attempts consume budget. No call can reset it.
    public init(allowedTools: Set<Tool> = [], attemptLimit: Int = 4) {
        self.allowedTools = allowedTools
        self.remainingAttempts = min(max(attemptLimit, 0), 8)
    }

    /// Calculator arguments are a JSON array [operation, left, right]. The
    /// operations are add/subtract/multiply/divide; division truncates toward zero.
    /// Operands must decode as integers in -1,000,000,000...1,000,000,000.
    public func invoke(_ name: String, arguments: Data) throws -> Int64 {
        guard remainingAttempts > 0 else { throw Rejection.attemptLimitReached }
        remainingAttempts -= 1
        guard name.utf8.prefix(33).count <= 32,
              let tool = Tool(rawValue: name), allowedTools.contains(tool) else {
            throw Rejection.unavailable
        }
        switch tool {
        case .integerCalculator:
            guard arguments.count <= 96,
                  let request = try? JSONDecoder().decode(Calculation.self, from: arguments) else {
                throw Rejection.invalidArguments
            }
            switch request.operation {
            case .add: return request.left + request.right
            case .subtract: return request.left - request.right
            case .multiply: return request.left * request.right
            case .divide:
                guard request.right != 0 else { throw Rejection.divisionByZero }
                return request.left / request.right
            }
        }
    }

    private struct Calculation: Decodable {
        enum Operation: String, Decodable {
            case add, subtract, multiply, divide
        }

        let operation: Operation
        let left: Int64
        let right: Int64

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            operation = try values.decode(Operation.self)
            left = try values.decode(Int64.self)
            right = try values.decode(Int64.self)
            let range: ClosedRange<Int64> = -1_000_000_000...1_000_000_000
            guard values.isAtEnd, range.contains(left), range.contains(right) else {
                throw Rejection.invalidArguments
            }
        }
    }
}
