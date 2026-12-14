import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

import java.io.BufferedWriter;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;

public class ExportFunctions extends GhidraScript {

    @Override
    public void run() throws Exception {

        // Read output CSV path passed by export-functions.sh.
        String[] args = getScriptArgs();

        if (args.length != 1 || args[0] == null ||
                args[0].trim().isEmpty()) {
            throw new IllegalArgumentException(
                "Usage: ExportFunctions.java <output.csv>"
            );
        }

        Path output = Paths.get(args[0])
            .toAbsolutePath()
            .normalize();

        Path parent = output.getParent();

        if (parent == null) {
            throw new IOException(
                "Output directory is missing"
            );
        }

        Files.createDirectories(parent);

        // Write to a temporary file first.
        Path temporary = Files.createTempFile(
            parent,
            "functions-",
            ".csv.tmp"
        );

        long count = 0;

        try {

            FunctionIterator functions =
                currentProgram.getFunctionManager()
                    .getFunctions(true);

            try (BufferedWriter writer = Files.newBufferedWriter(
                    temporary,
                    StandardCharsets.UTF_8)) {

                // CSV header.
                // recomp.py skips the first line.
                writer.write("address,size,is_thunk");
                writer.newLine();

                while (functions.hasNext()) {

                    // Stop immediately if Ghidra cancels the task.
                    monitor.checkCancelled();

                    Function function = functions.next();

                    // Number of addresses belonging to this function.
                    long size =
                        function.getBody().getNumAddresses();

                    if (size <= 0) {
                        continue;
                    }

                    // Column 1: absolute virtual address (hexadecimal).
                    long address =
                        function.getEntryPoint().getOffset();

                    writer.write(
                        Long.toHexString(address)
                    );

                    writer.write(",");

                    // Column 2: function size (decimal).
                    writer.write(
                        Long.toString(size)
                    );

                    writer.write(",");

                    // Column 3: thunk status.
                    writer.write(
                        function.isThunk() ? "true" : "false"
                    );

                    writer.newLine();

                    count++;

                    // Periodic progress information.
                    if (count % 10000 == 0) {
                        monitor.setMessage(
                            "Exported " + count + " functions..."
                        );
                    }
                }
            }

            // Never replace the existing CSV with an empty result.
            if (count == 0) {
                throw new IOException(
                    "Ghidra exported zero functions"
                );
            }

            // Replace the destination only after successful export.
            try {
                Files.move(
                    temporary,
                    output,
                    StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING
                );
            } catch (AtomicMoveNotSupportedException e) {
                Files.move(
                    temporary,
                    output,
                    StandardCopyOption.REPLACE_EXISTING
                );
            }

        } finally {

            // Remove temporary file if something failed.
            Files.deleteIfExists(temporary);
        }

        println("====================================");
        println("Ghidra function export successful.");
        println("Exported functions: " + count);
        println("Output CSV: " + output);
        println("====================================");
    }
}
