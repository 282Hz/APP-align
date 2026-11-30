using DocumentFormat.OpenXml.Packaging;
using DocumentFormat.OpenXml.Validation;
using var document = PresentationDocument.Open(args[0], false);
var errors = new OpenXmlValidator().Validate(document).ToList();
foreach (var error in errors) Console.Error.WriteLine($"{error.Part?.Uri} {error.Path?.XPath}: {error.Description}");
if (errors.Count != 0) Environment.Exit(1);
Console.WriteLine("PPTX Open XML schema validation passed.");
