import Foundation
import DockerClient

public struct ContainerStopper: ContainerStopping {
    private let docker: DockerDiscovery

    public init(docker: DockerDiscovery = DockerDiscovery()) { self.docker = docker }

    public func stop(id: String) async throws {
        // Looked for now, not when the app launched: the engine that listed
        // this container is not always the one that was running then.
        guard let client = docker.client() else { throw StopError.noDockerDaemon }
        do {
            try await client.stop(id: id)
        } catch {
            docker.engineDidNotAnswer()
            throw error
        }
    }
}
