
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;

import java.io.BufferedWriter;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;

public class ExportFunctions extends GhidraScript {

    @Override
    public void run() throws Exception {

        String[] args = getScriptArgs();

        if (args.length != 1) {
            throw new IllegalArgumentException(
                "Usage: ExportFunctions.java <output.csv>"
            );
        }

        Path output = Paths.get(args[0]).toAbsolutePath().normalize();
        Path parent = output.getParent();

        if (parent == null) {
            throw new IOException("Output directory is missing");
        }

        Files.createDirectories(parent);

        Path temporary = Files.createTempFile(
            parent, "functions-", ".csv.tmp"
        );

        long count = 0;

        try {
            try (BufferedWriter writer = Files.newBufferedWriter(
                    temporary, StandardCharsets.UTF_8)) {

                // Header is skipped by recomp.py.
                writer.write("address,size,is_thunk");
                writer.newLine();

                FunctionIterator functions =
                    currentProgram.getFunctionManager().getFunctions(true);

                while (functions.hasNext()) {

                    monitor.checkCanceled();

                    Function function = functions.next();

                    long size = function.getBody().getNumAddresses();

                    if (size <= 0) {
                        continue;
                    }

                    // Column 1: absolute virtual address in hexadecimal.
                    writer.write(
                        Long.toHexString(
                            function.getEntryPoint().getOffset()
                        )
                    );

                    writer.write(",");

                    // Column 2: function body size in decimal.
                    writer.write(Long.toString(size));

                    writer.write(",");

                    // Column 3: exact lowercase boolean for recomp.py.
                    writer.write(
                        function.isThunk() ? "true" : "false"
                    );

                    writer.newLine();
                    count++;
                }
            }

            if (count == 0) {
                throw new IOException(
                    "Ghidra exported zero functions"
                );
            }

            Files.move(
                temporary,
                output,
                StandardCopyOption.REPLACE_EXISTING
            );

        } finally {
            Files.deleteIfExists(temporary);
        }

        println("Exported " + count + " functions.");
        println("CSV: " + output);
    }
}
