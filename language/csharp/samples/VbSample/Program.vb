Imports System.Collections.Generic
Imports System.Text.Json.Nodes
Imports Praxo.Core

Module Program
    Class EchoModel
        Implements IModel

        Public Function Generate(request As Request) As Response Implements IModel.Generate
            If request.Messages.Exists(Function(message) message.Role = Roles.Tool) Then
                Return New Response With {.Message = Message.Assistant("hello from VB")}
            End If
            Dim toolCall As New ToolCall With {
                .Id = "echo-1",
                .Name = "echo",
                .Arguments = New JsonObject()
            }
            Return New Response With {
                .Message = Message.Assistant("", New List(Of ToolCall) From {toolCall})
            }
        End Function
    End Class

    NotInheritable Class SamplePolicy
        Implements IPolicyHook

        Private ReadOnly _allow As Boolean

        Public Sub New(allow As Boolean)
            _allow = allow
        End Sub

        Public Function Authorize(action As Action) As Decision Implements IPolicyHook.Authorize
            If action.Kind = "model.generate" Then
                Return Decision.Allow("sample model")
            End If
            If action.Kind = "tool.invoke" AndAlso action.ToolName = "echo" Then
                Return If(_allow, Decision.Allow("sample echo"), Decision.Deny("sample deny"))
            End If
            Return Decision.Deny("unsupported action")
        End Function
    End Class

    Function RunSample(allow As Boolean) As Integer
        Dim effects As Integer() = {0}
        Dim registry As New ToolRegistry()
        registry.Register(New FuncTool("echo", "Echo arguments",
            New Func(Of JsonObject, JsonNode)(Function(arguments)
                effects(0) += 1
                Return New JsonObject()
            End Function)))
        Dim options As New AgentOptions(New EchoModel())
        options.Tools = registry
        options.Policy = New SamplePolicy(allow)
        options.Scope = ToolScope.Named("echo")
        options.RequirePolicy = True
        options.RequireToolScope = True
        options.MaxSteps = 4
        If allow Then
            Dim result = New Agent(options).Run(New Session("allowed"), "hello")
            If result.Output <> "hello from VB" OrElse effects(0) <> 1 Then
                Throw New InvalidOperationException("unexpected allowed result: " & result.Output)
            End If
            Return effects(0)
        End If
        Dim denied As Boolean = False
        Try
            Dim ignored = New Agent(options).Run(New Session("denied"), "hello")
        Catch caught As PraxoException
            denied = caught.Code = "AGENT_POLICY_DENIED"
        End Try
        If Not denied OrElse effects(0) <> 0 Then
            Throw New InvalidOperationException("deny path did not preserve zero effects")
        End If
        Return effects(0)
    End Function

    Sub Main()
        Dim allowed = RunSample(True)
        Dim denied = RunSample(False)
        If allowed <> 1 OrElse denied <> 0 Then
            Throw New InvalidOperationException("unexpected sample effect counts")
        End If
        Console.WriteLine("VB.NET sample passed: hello from VB")
    End Sub
End Module
