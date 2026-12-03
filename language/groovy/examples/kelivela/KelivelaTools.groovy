package kelivela

import com.axisvela.kelivela.Client
import com.axisvela.praxo.tool.Tool

class KelivelaTools {
    private final Client client
    private final String sandboxId

    KelivelaTools(Client client, String sandboxId) {
        this.client = client
        this.sandboxId = sandboxId
    }

    List<Tool> tools() {
        [
            tool('fs.read', 'Read a UTF-8 file from the remote sandbox.') { args ->
                def result = client.readFile(sandboxId, args.path as String)
                [path: args.path, content: new String(result.data())]
            },
            tool('fs.write', 'Write a UTF-8 file in the remote sandbox.') { args ->
                def entry = client.writeFile(sandboxId, args.path as String,
                    (args.content as String).bytes, '')
                [path: entry.path(), size: entry.size()]
            },
            tool('fs.list', 'List files in a remote sandbox directory.') { args ->
                [entries: client.listEntries(sandboxId, (args.path ?: '') as String)]
            },
            tool('fs.delete', 'Delete a file or directory in the remote sandbox.') { args ->
                client.deleteFile(sandboxId, args.path as String, (args.recursive ?: false) as boolean)
                [path: args.path, status: 'deleted']
            },
            tool('fs.execute', 'Execute a command in the remote sandbox.') { args ->
                def operation = client.submitOperation(sandboxId, UUID.randomUUID().toString(),
                    new Client.SubmitOperationRequest('command', args.command as List<String>))
                def result = client.waitOperation(operation.id(), java.time.Duration.ofSeconds(35))
                [exitCode: result.exitCode() ?: 0, stdout: result.stdout() ?: '', stderr: result.stderr() ?: '']
            },
        ]
    }

    private static Tool tool(String name, String description, Closure invoke) {
        new Tool() {
            String name() { name }
            String description() { description }
            Object invoke(Map<String, Object> arguments) { invoke.call(arguments) }
        }
    }
}
